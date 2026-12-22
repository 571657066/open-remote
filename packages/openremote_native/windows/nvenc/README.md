NVIDIA NVENC API header (`nvEncodeAPI.h`, API 11.1) from FFmpeg/nv-codec-headers
tag `n11.1.5.3` (commit `43d91706e097565f57b311e567f0219838bcc2f6`), unmodified,
MIT licensed. API 11.1 supports NVIDIA Windows drivers from 471.41 onward.

The runtime (`nvEncodeAPI64.dll`) comes with the NVIDIA display driver and is
loaded dynamically at runtime via `LoadLibraryW`; without it the host falls back
to FFmpeg / Media Foundation / software.

Source: https://github.com/FFmpeg/nv-codec-headers (`include/ffnvcodec/nvEncodeAPI.h`)
