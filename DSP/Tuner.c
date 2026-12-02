#include "GuitarDSP.h"
#include "kiss_fft.h"
#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

enum { WINDOW = 1024, FFT_SIZE = 2048, RING = 32768 };
static const double openStrings[] = {82.40688923, 110, 146.83238396, 195.99771799, 246.94165063, 329.62755691};
double gt_string_hz(int i) { return (i >= 0 && i < 6) ? openStrings[i] : 0; }

struct GTTuner {
    atomic_uint writeIndex, readIndex;
    float ring[RING], history[WINDOW];
    kiss_fft_cpx input[FFT_SIZE], spectrum[FFT_SIZE];
    kiss_fft_cfg forward, inverse;
    double sums[WINDOW + 1], similarity[WINDOW];
    double rawRate, rate, decimationSum, filteredCents, stableSince, lastTime;
    uint64_t total;
    int decimation, partial, position, filled, previousString, previousLock;
};

GTTuner *gt_tuner_create(double rate) {
    if (!isfinite(rate) || rate < 8000 || rate > 192000) return NULL;
    GTTuner *t = calloc(1, sizeof(*t));
    if (!t) return NULL;
    t->forward = kiss_fft_alloc(FFT_SIZE, 0, NULL, NULL);
    t->inverse = kiss_fft_alloc(FFT_SIZE, 1, NULL, NULL);
    if (!t->forward || !t->inverse) { gt_tuner_destroy(t); return NULL; }
    atomic_init(&t->writeIndex, 0); atomic_init(&t->readIndex, 0);
    t->rawRate = rate;
    t->decimation = (int)fmax(1, round(rate / 12000.0));
    t->rate = rate / t->decimation;
    t->previousString = -1; t->previousLock = -2; t->stableSince = -1;
    return t;
}

void gt_tuner_destroy(GTTuner *t) {
    if (!t) return;
    free(t->forward); free(t->inverse); free(t);
}

void gt_tuner_push(GTTuner *t, const float *samples, int count) {
    if (!t || !samples || count <= 0) return;
    unsigned w = atomic_load_explicit(&t->writeIndex, memory_order_relaxed);
    unsigned r = atomic_load_explicit(&t->readIndex, memory_order_acquire);
    unsigned room = RING - (w - r);
    unsigned n = (unsigned)count < room ? (unsigned)count : room;
    unsigned offset = w % RING;
    unsigned first = n < RING - offset ? n : RING - offset;
    memcpy(t->ring + offset, samples, first * sizeof(float));
    memcpy(t->ring, samples + first, (n - first) * sizeof(float));
    atomic_store_explicit(&t->writeIndex, w + n, memory_order_release);
}

static void clearTracking(GTTuner *t) { t->previousString = -1; t->stableSince = -1; }

// The normalized square difference uses FFT autocorrelation and an energy prefix sum.
// Look for the first well-supported peak, then interpolate around it at sub-sample resolution.
static double detect(GTTuner *t, bool *quiet) {
    double mean = 0;
    for (int j = 0; j < WINDOW; ++j) mean += t->history[j];
    mean /= WINDOW;
    for (int j = 0; j < WINDOW; ++j) {
        double x = t->history[(t->position + j) % WINDOW] - mean;
        t->input[j] = (kiss_fft_cpx){(float)x, 0};
        t->sums[j+1] = t->sums[j] + x*x;
    }
    *quiet = t->sums[WINDOW] / WINDOW < 0.00000225;
    if (*quiet) return 0;
    memset(t->input + WINDOW, 0, WINDOW * sizeof(kiss_fft_cpx));
    kiss_fft(t->forward, t->input, t->spectrum);
    for (int j = 0; j < FFT_SIZE; ++j) {
        kiss_fft_cpx z = t->spectrum[j];
        t->spectrum[j] = (kiss_fft_cpx){z.r*z.r + z.i*z.i, 0};
    }
    kiss_fft(t->inverse, t->spectrum, t->input);
    int lo = (int)floor(t->rate/470), hi = (int)ceil(t->rate/55);
    for (int lag = lo-1; lag <= hi+1; ++lag) {
        double energy = t->sums[WINDOW-lag] + t->sums[WINDOW] - t->sums[lag];
        t->similarity[lag] = (2.0/FFT_SIZE) * t->input[lag].r / fmax(energy, 1e-12);
    }
    double best = 0;
    for (int k = lo; k <= hi; ++k)
        if (t->similarity[k] > best) best = t->similarity[k];
    double threshold = fmax(0.89, best * 0.965);
    for (int k = lo; k <= hi; ++k) {
        double a = t->similarity[k-1], b = t->similarity[k], c = t->similarity[k+1];
        if (b < threshold || a >= b || c > b) continue;
        double curvature = a - 2*b + c;
        double correction = fabs(curvature) > 1e-8 ? 0.5 * (a-c) / curvature : 0;
        return t->rate / (k + correction);
    }
    return 0;
}

bool gt_tuner_poll(GTTuner *t, int lock, GTReading *out) {
    if (!t || !out) return false;
    unsigned r = atomic_load_explicit(&t->readIndex, memory_order_relaxed);
    unsigned w = atomic_load_explicit(&t->writeIndex, memory_order_acquire);
    if (r == w) return false;
    // Drop old input after a stalled consumer. Do not join two non-contiguous windows.
    if (w-r > (unsigned)(t->rawRate * 0.24)) {
        r = w - (unsigned)(t->rawRate * 0.12);
        t->filled = 0; t->partial = 0; t->decimationSum = 0; clearTracking(t);
    }
    while (r != w) {
        t->decimationSum += t->ring[r++ % RING];
        if (++t->partial != t->decimation) continue;
        t->history[t->position] = (float)(t->decimationSum / t->partial);
        t->position = (t->position + 1) % WINDOW;
        if (t->filled < WINDOW) ++t->filled;
        t->partial = 0; t->decimationSum = 0; ++t->total;
    }
    atomic_store_explicit(&t->readIndex, r, memory_order_release);
    *out = (GTReading){.state = 0, .stringIndex = -1};
    if (t->filled < WINDOW) return true;
    bool quiet = false;
    double hz = detect(t, &quiet);
    if (hz <= 0) { clearTracking(t); out->state = quiet ? 0 : 5; return true; }
    int target = lock;
    if (target < 0 || target >= 6) {
        target = 0;
        for (int i = 1; i < 6; ++i)
            if (fabs(log2(hz/openStrings[i])) < fabs(log2(hz/openStrings[target]))) target = i;
    }
    double cents = 1200 * log2(hz/openStrings[target]);
    if (lock < 0 && fabs(cents) > 170) { clearTracking(t); out->state = 5; return true; }
    double now = t->total / t->rate;
    if (target != t->previousString || lock != t->previousLock || fabs(cents-t->filteredCents) > 32) {
        t->filteredCents = cents; t->stableSince = -1;
    } else {
        double alpha = 1 - exp(-(now - t->lastTime)/0.045);
        t->filteredCents += alpha * (cents - t->filteredCents);
    }
    t->lastTime = now; t->previousString = target; t->previousLock = lock;
    int state;
    if (fabs(t->filteredCents) > 5) {
        t->stableSince = -1; state = t->filteredCents < 0 ? 1 : 4;
    } else {
        if (t->stableSince < 0) t->stableSince = now;
        state = now - t->stableSince >= 0.30 ? 3 : 2;
    }
    *out = (GTReading){state, target, openStrings[target]*exp2(t->filteredCents/1200), t->filteredCents};
    return true;
}
