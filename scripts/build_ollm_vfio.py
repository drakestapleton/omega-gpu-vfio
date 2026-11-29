"""
Compose our L1340-hardened pure-OM-2 zero-driver VFIO compute engine (vfio_compute.om)
directly into omega-helix (ollm-gb10-vfio) as nvdrv=2!
- IOVA_COMP = VA_COMP = 0x10_0000_0000 (64 GiB, disjoint from all 3 IORT RMR carveouts)
- Multi-PD0 5-level Blackwell GMMU (16 PD0s = 8 GiB /dev/shm/omega_vfio_pool)
- Fixed 64-bit PDB low-word mask (0xfffff000) for omc mapset width=4
- ZERO C, ZERO gcc, ZERO custom .ko, ZERO nvidia.ko, ZERO CUDA.
"""
import os, re

POOL_BYTES = 8589934592  # 8 GiB (16 PD0s x 512 MiB; fits easily in 61 GiB /dev/shm)
POOL_N2M   = POOL_BYTES // 2097152  # 4096 x 2 MiB chunks

vfio_src = open(os.path.expanduser("~/work/omega-gpu-vfio/src/vfio_compute.om")).read()
hx_src   = open(os.path.expanduser("~/work/omega-helix-v021/build/ollm-gb10.om")).read()

cut = vfio_src.index("\nfn step_run_m16 to int\n")
vf_core = vfio_src[:cut]
if vf_core.startswith("om2\n"):
    vf_core = vf_core[4:]

old_h5 = """t_d0 = monons
sz_c = get g_comp 0
h5 = mapnew neg int 1 0 sz_c 3 34
if le h5 0
ret fail 20 h5
end
put mh 5 h5
r = dma_map cfd h5 IOVA_COMP"""

new_h5 = """t_d0 = monons
sz_c = get g_comp 0
pfd = int fopen p_shm 0 len p_shm 2 0
if lt pfd 0
ret fail 20 long pfd
end
put fds 4 pfd
h5 = mapnew pfd 0 sz_c 3 1
if le h5 0
ret fail 20 h5
end
put mh 5 h5
r = dma_map cfd h5 IOVA_COMP"""

assert old_h5 in vf_core, "old_h5 not found in vfio_compute.om"
vf_core = vf_core.replace(old_h5, new_h5, 1)
vf_core = vf_core.replace("global fds int 4", "global fds int 5", 1)
vf_core = vf_core.replace("for j ulong 4", "for j ulong 5", 1)
vf_core = vf_core.replace(
    'text p_bnd  "/aienos/spark-bundle.img"',
    'text p_bnd  "/aienos/spark-bundle.img"\ntext p_shm  "/dev/shm/omega_vfio_pool"',
    1,
)
vf_core = vf_core.replace("r = write 1 obuf 0 n", "r = write 2 obuf 0 n", 1)

defs = set()
for m in re.finditer(r"^(?:fn|global|const|text)\s+([A-Za-z_][A-Za-z0-9_]*)\b", vf_core, re.M):
    defs.add(m.group(1))
pat = re.compile(r"\b(" + "|".join(sorted(defs, key=len, reverse=True)) + r")\b")
prefixed_lines = []
for line in vf_core.splitlines(True):
    if line.startswith("note "):
        prefixed_lines.append(line)
    else:
        parts = line.split('"')
        for i in range(0, len(parts), 2):
            parts[i] = pat.sub(r"vf_\1", parts[i])
        prefixed_lines.append('"'.join(parts))
vf_prefixed = "".join(prefixed_lines)

vf_bridge = f"""
note === L1340-Hardened 8 GiB 64-bit IOVA Pure-OM-2 Zero-Driver VFIO Bridge (nvdrv=2) ===
fn vfio_ctx_full to bool
if ne get nvfault 0 0
put nverr 0 neg long 5
ret false
end
if ne get nvstate 0 0
put nverr 0 neg long 16
ret false
end
put nvstate 0 1
put nvdrv 0 2
put nvnext 0 68719476736
for i ulong len nvfd
put nvfd i neg int 1
end
for i ulong len nvobj
put nvobj i 0
end
put nverr 0 0
put nvstage 0 1
put vf_g_comp 0 {POOL_BYTES}
put vf_g_comp 1 {POOL_N2M}
put vf_g_comp 2 0
put vf_g_comp 3 8
for i ulong 5
put vf_fds i neg int 1
end
for i ulong 9
put vf_efds i neg int 1
end
for i ulong 8
put vf_mh i 0
end
put vf_cused 0 0
if ne vf_step_vfio_open 0
vf_cleanup
put nverr 0 neg long 19
ret false
end
if ne vf_step_dma_and_flush 0
vf_cleanup
put nverr 0 neg long 12
ret false
end
if ne vf_step_parse_bundle 0
vf_cleanup
put nverr 0 neg long 2
ret false
end
if ne vf_step_build_arena 0
vf_cleanup
put nverr 0 neg long 12
ret false
end
if ne vf_step_sec2_boot 0
vf_cleanup
put nverr 0 neg long 5
ret false
end
if ne vf_step_gsp_handshake 0
vf_cleanup
put nverr 0 neg long 5
ret false
end
if ne vf_step_stagec_facts 0
vf_step_gsp_unload
vf_cleanup
put nverr 0 neg long 5
ret false
end
if ne vf_step_build_gmmu 0
vf_step_gsp_unload
vf_cleanup
put nverr 0 neg long 12
ret false
end
if ne vf_step_stagec_alloc 0
vf_step_gsp_unload
vf_cleanup
put nverr 0 neg long 5
ret false
end
put nvreg 1 1
put nvstage 0 17
ret true
end

fn vfio_ctx_alloc_ex want ulong cached bool zero bool to long
if or eq get nvreg 1 0 ne get nvfault 0 0
put nverr 0 neg long 5
ret neg long 1
end
if or eq want 0 gt want {POOL_BYTES}
put nverr 0 neg long 22
ret neg long 1
end
size = mul div add want 4095 4096 4096
slot = ulong 96
for i ulong 96
if and eq slot 96 eq get nvmflag i 0
slot = i
end
end
if eq slot 96
put nverr 0 neg long 24
ret neg long 1
end
off = vf_c_take size 4096
if eq off 0
put nverr 0 neg long 12
put nvfault 0 1
ret neg long 1
end
va = add vf_VA_COMP off
m = maphold va size
if le m 0
put nverr 0 m
put nvfault 0 1
ret neg long 1
end
r = mapbind m get vf_fds 4 off 3
if ne r 0
d = mapdrop m
put nverr 0 r
put nvfault 0 1
ret neg long 1
end
put nvmobj slot uint add slot 1
put nvmlen slot size
put nvmmap slot m
put nvmaddr slot va
put nvmflag slot 3
if zero
agzero m size
end
ret m
end

fn vfio_ctx_bind_fifo to bool
bfifo = get vf_cinfo 21
va_f = add vf_VA_COMP bfifo
mf = maphold va_f 65536
if le mf 0
put nverr 0 mf
ret false
end
r = mapbind mf get vf_fds 4 bfifo 3
if ne r 0
d = mapdrop mf
put nverr 0 r
ret false
end
agzero mf 65536
put nvfifo 0 mf
slot = ulong 96
for i ulong 96
if and eq slot 96 eq get nvmflag i 0
slot = i
end
end
if lt slot 96
put nvmobj slot uint add slot 1
put nvmlen slot 65536
put nvmmap slot mf
put nvmaddr slot va_f
put nvmflag slot 3
end
ret true
end

fn vfio_ctx_chan to bool
if or eq get nvreg 1 0 ne get nvfault 0 0
put nverr 0 neg long 16
ret false
end
if ne get nvsched 0 0
put nverr 0 neg long 16
ret false
end
if not vfio_ctx_bind_fifo
ret false
end
bfifo = get vf_cinfo 21
va_f = add vf_VA_COMP bfifo
vf_rma_zero
put vf_rma 0 get vf_cinfo 11
chid = vf_agpu_rm_arg 1
if ge chid 1000000
put nverr 0 neg long 5
ret false
end
put vf_cinfo 15 chid
if ne vf_rm_alloc4_call 7 3252158464 3735879681 3735879684 3735879683 0
put nverr 0 neg long 5
ret false
end
vf_rma_zero
put vf_rma 0 3252158464
put vf_rma 1 3735879684
put vf_rma 2 add vf_IOVA_COMP get vf_cinfo 29
put vf_rma 3 get vf_cinfo 12
put vf_rma 4 add vf_IOVA_COMP get vf_cinfo 30
put vf_rma 5 get vf_cinfo 12
if ne vf_rm_rpc_call 1 12 0
put nverr 0 neg long 5
ret false
end
if ne vf_rm_alloc4_call 8 3252158464 3735879684 3735879685 3735879683 0
put nverr 0 neg long 5
ret false
end
vf_rma_zero
put vf_rma 0 3252158464
put vf_rma 1 3735879684
put vf_rma 2 3735879686
put vf_rma 3 get vf_cinfo 14
put vf_rma 4 1
put vf_rma 5 va_f
put vf_rma 6 1024
put vf_rma 7 chid
put vf_rma 8 3735879685
put vf_rma 9 0
put vf_rma 10 2
put vf_rma 11 8192
put vf_rma 12 add vf_IOVA_COMP get vf_cinfo 28
put vf_rma 13 add vf_IOVA_COMP add bfifo 8192
put vf_rma 14 0
put vf_rma 15 add vf_IOVA_COMP get vf_cinfo 29
put vf_rma 16 get vf_cinfo 12
put vf_rma 17 add vf_IOVA_COMP get vf_cinfo 35
put vf_rma 18 4096
put vf_rma 19 0
put vf_rma 20 1
put vf_rma 21 0
if ne vf_rm_rpc_call 2 9 0
put nverr 0 neg long 5
ret false
end
root_io = add vf_IOVA_COMP get vf_cinfo 20
old_sc = vf_c_r32 add get vf_cinfo 28 0x2a0
if ne and old_sc 4095 1
vf_c_w32 add get vf_cinfo 28 0x2a0 or and root_io 0xfffff000 and old_sc 4095
vf_c_w32 add get vf_cinfo 28 0x2a4 shr root_io 32
cpufence
end
if ne vf_step_stagec_promote 0
put nverr 0 neg long 5
ret false
end
if ne vf_rm_alloc4_call 10 3252158464 3735879686 3735879687 get vf_cinfo 13 0
put nverr 0 neg long 5
ret false
end
vf_rma_zero
put vf_rma 0 get vf_cinfo 10
put vf_rma 1 chid
tok = vf_agpu_rm_arg 4
if eq tok 1000008
put nverr 0 neg long 5
ret false
end
put nvtoken 0 uint tok
vf_rma_zero
put vf_rma 0 3252158464
put vf_rma 1 3735879684
if ne vf_rm_rpc_call 1 15 0
put nverr 0 neg long 5
ret false
end
put nvbar 0 get vf_mh 0
put nvsched 0 1
put nvstage 0 39
ret true
end

fn vfio_ctx_stop to bool
for i ulong 96
if ne and get nvmflag i 2 0
d = mapdrop get nvmmap i
put nvmflag i 0
put nvmmap i 0
put nvmaddr i 0
put nvmlen i 0
put nvmobj i 0
end
end
put nvbar 0 0
put nvfifo 0 0
put nvnotify 0 0
put nvsched 0 0
put nvreg 1 0
put nvstate 0 0
vf_step_gsp_unload
vf_cleanup
ret true
end
"""

ctx_marker = 'text nvctl "/dev/nvidiactl"'
assert ctx_marker in hx_src, "context.om marker not found"
hx_src = hx_src.replace(ctx_marker, vf_prefixed + "\n" + ctx_marker, 1)

agz_end = "fn agalloc_ex want ulong cached bool zero bool to long"
assert agz_end in hx_src
hx_src = hx_src.replace(agz_end, vf_bridge + "\n" + agz_end, 1)

old_nvfull = "fn nvfull to bool\nif ag_want\nret agfull\nend"
new_nvfull = """fn nvfull to bool
if ag_want
r_ag = fopen agdev 0 len agdev 524290 0
if ge r_ag 0
c_ag = fclose int r_ag
ret agfull
end
ret vfio_ctx_full
end"""
assert old_nvfull in hx_src
hx_src = hx_src.replace(old_nvfull, new_nvfull, 1)

old_alloc = "fn nvalloc_ex want ulong cached bool zero bool to long\nif ne get nvdrv 0 0\nret agalloc_ex want cached zero\nend"
new_alloc = """fn nvalloc_ex want ulong cached bool zero bool to long
if eq get nvdrv 0 2
ret vfio_ctx_alloc_ex want cached zero
end
if ne get nvdrv 0 0
ret agalloc_ex want cached zero
end"""
assert old_alloc in hx_src
hx_src = hx_src.replace(old_alloc, new_alloc, 1)

old_chan = "fn nvchan to bool\nif ne get nvdrv 0 0\nret agchan\nend"
new_chan = """fn nvchan to bool
if eq get nvdrv 0 2
ret vfio_ctx_chan
end
if ne get nvdrv 0 0
ret agchan
end"""
assert old_chan in hx_src
hx_src = hx_src.replace(old_chan, new_chan, 1)

old_push = "r = mapset get nvbar 0 144 4 ulong get nvtoken 0"
new_push = """if eq get nvdrv 0 2
r = mapset get nvbar 0 12255376 4 ulong get nvtoken 0
else
r = mapset get nvbar 0 144 4 ulong get nvtoken 0
end"""
assert old_push in hx_src
hx_src = hx_src.replace(old_push, new_push, 1)

old_stop = "fn nvstop to bool\nif eq get nvstate 0 0\nret true\nend"
new_stop = """fn nvstop to bool
if eq get nvstate 0 0
ret true
end
if eq get nvdrv 0 2
ret vfio_ctx_stop
end"""
assert old_stop in hx_src
hx_src = hx_src.replace(old_stop, new_stop, 1)

out_om = os.path.expanduser("~/work/omega-helix-v021/build/ollm-gb10-vfio.om")
open(out_om, "w").write(hx_src)
print(f"Wrote {out_om} ({len(hx_src)} bytes)")
