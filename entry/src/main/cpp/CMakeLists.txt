cmake_minimum_required(VERSION 3.5.0)
project(imagetoolbox_native)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_FLAGS "${CMAKE_CXX_FLAGS} -O2")

add_library(itbnative SHARED napi_init.cpp document_detector.cpp image_tracer.cpp seam_carver.cpp digests.cpp
    codecs.cpp lzma.cpp lz4.cpp bzip2.cpp zstd.cpp brotli.cpp ppmd.cpp kdf.cpp aes.cpp rar.cpp rarunpack.cpp rartest.cpp filters_more.cpp
    fractal.cpp)
# Compression Lab SSIM kernel (ImageDiff.ets ssimMap in C++)
target_sources(itbnative PRIVATE ssim.cpp)
# ImageQuant palette quantisation (PngEncoder.ets medianCut / refinePalette / mapPixels in C++)
target_sources(itbnative PRIVATE png_quant.cpp)
target_link_libraries(itbnative PUBLIC libace_napi.z.so)
# the kernels stay optimized in debug builds too (the debug flags come before these)
target_compile_options(itbnative PRIVATE -O3)
# fractal.cpp must match FractalEngine.ets pixel for pixel: no fused multiply-add (JavaScript rounds every step)
set_source_files_properties(fractal.cpp PROPERTIES COMPILE_OPTIONS "-ffp-contract=off")
# ssim.cpp must match ImageDiff.ets ssimMap (Compression Lab scores): no fused multiply-add either
set_source_files_properties(ssim.cpp PROPERTIES COMPILE_OPTIONS "-ffp-contract=off")
# png_quant.cpp must match PngEncoder.ets (ImageQuant palette and dither): no fused multiply-add either
set_source_files_properties(png_quant.cpp PROPERTIES COMPILE_OPTIONS "-ffp-contract=off")
