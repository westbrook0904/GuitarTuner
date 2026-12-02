#include "GuitarDSP.h"
#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

struct GTClock {
    double rate, nextFrame;
    uint64_t frame;
    uint32_t serial;
    atomic_uint pending;
    atomic_uint_fast64_t visible;
    int bpm, meter, sound, nextBeat, cursor, waveLength;
    float *waves;
    const float *current;
};

static int bounded(int v, int low, int high) { return v < low ? low : v > high ? high : v; }
static unsigned settings(int bpm, int meter, int sound) {
    return (unsigned)(bounded(bpm,20,200) | (bounded(meter,0,3)<<8) | (bounded(sound,0,2)<<10));
}

static void buildWaves(GTClock *c) {
    const double tau = 6.283185307179586;
    for (int voice = 0; voice < 3; ++voice) {
        for (int accent = 0; accent < 3; ++accent) {
            float *out = c->waves + (voice * 3 + accent) * c->waveLength;
            double pitch = accent == 2 ? 1.34 : accent == 1 ? 1.16 : 1;
            double gain = accent == 2 ? 0.82 : accent == 1 ? 0.63 : 0.48;
            uint32_t seed = 8231;
            double previousNoise = 0;
            for (int i = 0; i < c->waveLength; ++i) {
                double t = i / c->rate, v;
                if (voice == 0) {
                    v = 0.67*sin(tau*780*pitch*t)*exp(-78*t) + 0.33*sin(tau*1347*pitch*t)*exp(-130*t);
                } else if (voice == 1) {
                    seed = 1664525u * seed + 1013904223u;
                    double noise = (double)seed / 2147483648.0 - 1;
                    v = 0.32*(noise-previousNoise)*exp(-160*t) + 0.38*sin(tau*1830*pitch*t)*exp(-115*t);
                    previousNoise = noise;
                } else {
                    v = sin(tau*1020*pitch*t)*exp(-56*t);
                }
                double attack = fmin(1.0, t/0.0008);
                double release = fmin(1.0, (c->waveLength-1-i)/(c->rate*0.004));
                out[i] = (float)(v*gain*attack*release);
            }
        }
    }
}

GTClock *gt_clock_create(double rate, int bpm, int meter, int sound) {
    if (!isfinite(rate) || rate < 8000 || rate > 192000) return NULL;
    GTClock *c = calloc(1,sizeof(*c));
    if (!c) return NULL;
    c->rate = rate; c->waveLength = (int)ceil(rate*0.075);
    c->waves = calloc((size_t)(9*c->waveLength),sizeof(float));
    if (!c->waves) { free(c); return NULL; }
    atomic_init(&c->pending,settings(bpm,meter,sound));
    atomic_init(&c->visible,0); buildWaves(c);
    return c;
}
void gt_clock_destroy(GTClock *c) { if (c) { free(c->waves); free(c); } }
void gt_clock_configure(GTClock *c, int bpm, int meter, int sound) {
    atomic_store_explicit(&c->pending, settings(bpm,meter,sound), memory_order_release);
}

static void beginBeat(GTClock *c) {
    static const int beats[] = {2,3,4,6};
    unsigned s = atomic_load_explicit(&c->pending,memory_order_acquire);
    int i = c->nextBeat;
    if (i == 0) c->meter = (s>>8)&3;
    if (c->meter != 3 || i%3 == 0) { c->bpm = s&255; c->sound = (s>>10)&3; }
    int accent = i == 0 ? 2 : (c->meter == 3 && i == 3 ? 1 : 0);
    c->current = c->waves + (3*c->sound+accent)*c->waveLength;
    c->cursor = 0;
    uint64_t visible = ((uint64_t)++c->serial<<32) | ((unsigned)c->sound<<16) |
                       ((unsigned)c->bpm<<8) | ((unsigned)c->meter<<4) | (unsigned)i;
    atomic_store_explicit(&c->visible,visible,memory_order_release);
    c->nextBeat = (i+1)%beats[c->meter];
    // Preserve fractional frames across subdivisions and live tempo changes.
    c->nextFrame += c->rate * 60.0 / (c->bpm * (c->meter == 3 ? 3 : 1));
}

void gt_clock_render(GTClock *c, float *out, int count) {
    while (count > 0) {
        uint64_t boundary = (uint64_t)llround(c->nextFrame);
        if (c->frame >= boundary) { beginBeat(c); boundary = (uint64_t)llround(c->nextFrame); }
        int n = (int)fmin(count, (double)(boundary-c->frame));
        int voiced = bounded(c->waveLength - c->cursor,0,n);
        if (voiced) { memcpy(out,c->current+c->cursor,(size_t)voiced*sizeof(float)); c->cursor += voiced; }
        if (n > voiced) memset(out+voiced,0,(size_t)(n-voiced)*sizeof(float));
        c->frame += n; out += n; count -= n;
    }
}

GTBeat gt_clock_state(const GTClock *c) {
    uint64_t s = atomic_load_explicit(&c->visible,memory_order_acquire);
    return (GTBeat){(int)(s&15),(int)((s>>4)&3),(int)((s>>8)&255),(int)((s>>16)&3),(uint32_t)(s>>32)};
}
