<!-- vendored: manifest for the _ref/ vendored extracts (kept with them); excluded from prose linting like the files it lists. -->
# _ref/ — verified small reference files (fetched 2026-12-19, all < 1 MB)

| File | Source URL | Purpose |
|---|---|---|
| llama_CMakeLists.txt | https://raw.githubusercontent.com/ggml-org/llama.cpp/master/CMakeLists.txt | root build (context) |
| llama_ggml_cuda_CMakeLists.txt | https://raw.githubusercontent.com/ggml-org/llama.cpp/master/ggml/src/ggml-cuda/CMakeLists.txt | sm_70 in default arch list; "70 == V100" comment; CUDA<13 guard |
| open_gpu_README.md | https://raw.githubusercontent.com/NVIDIA/open-gpu-kernel-modules/main/README.md | "open modules … any Turing or later GPU"; kernel support "4.15 or newer" |
| kernel-parameters-6.6.txt | https://raw.githubusercontent.com/torvalds/linux/v6.6/Documentation/admin-guide/kernel-parameters.txt | boot-param syntax for survival kit (pci=noaer, pcie_ports=native, pcie_aspm=off, iommu.passthrough, pci=realloc/nomsi; assign-busses/nocrs marked [X86]) |
| arg.cpp (the duplicate `_ref/arg_tmp.cpp` copy was removed 2026-12-21; the tracked copy is `serve/research/arg.cpp`) | https://raw.githubusercontent.com/ggml-org/llama.cpp/master/common/arg.cpp | flag verification: -dev/--device, -ot/--override-tensor, -ncmoe/--n-cpu-moe, -sm/--split-mode, -ctk, -fa, spec-draft incl. DFLASH/DFLASH2 types |
| fattn.cu / fattn-common.cuh / fattn-mma-f16.cuh / fattn-tile.cuh | https://raw.githubusercontent.com/ggml-org/llama.cpp/master/ggml/src/ggml-cuda/ | Volta FA paths: GGML_CUDA_CC_VOLTA, volta_mma_available(), get_config_volta ("TODO tune specifically for Volta") |

Verification method: HTTP 200 fetch + grep of the cited strings (commands run 2026-12-19 from
this workstation; see session transcript). These files are evidence copies, not modifications.