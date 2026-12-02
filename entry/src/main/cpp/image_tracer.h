// Port of feature/svg-maker data/tracer/ImageTracer.kt (the source's raster -> SVG tracer) with its
// SvgListener output (AndroidSvgManager writes every Double part with Double.toString()).
#pragma once

#include <cstdint>
#include <string>

namespace itb {

struct TracerOptions {
    float lineThreshold = 1.f;
    float quadraticThreshold = 1.f;
    float pathOmit = 8.f;
    float colorSampling = 1.f;
    float numberOfColors = 16.f;
    float minColorRatio = 0.02f;
    float colorQuantCycles = 3.f;
    float scale = 1.f;
    float roundCoords = 1.f;
    float lineControlPointRadius = 0.f;
    float quadraticControlPointRadius = 0.f;
    float description = 1.f;
    float viewBox = 0.f;
    float blurRadius = 0.f;
    float blurDelta = 20.f;
    float seed = 0.f;
};

// rgba: straight RGBA pixels, w * h * 4 bytes; appVersion goes into the description signature
std::string ImageToSvg(const uint8_t *rgba, int w, int h, const TracerOptions &o, const std::string &appVersion);

}  // namespace itb
