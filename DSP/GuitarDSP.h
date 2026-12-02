#ifndef GUITAR_DSP_H
#define GUITAR_DSP_H

#include <stdint.h>
#include <stdbool.h>

// One microphone writer and one analysis consumer. Create and destroy off the audio thread.
typedef struct GTTuner GTTuner;
typedef struct {
    int state;       // 0 quiet, 1 flat, 2 settling, 3 tuned, 4 sharp, 5 uncertain
    int stringIndex; // 0 = sixth string; -1 = undetermined
    double frequency;
    double cents;
} GTReading;
GTTuner *gt_tuner_create(double sampleRate);
void gt_tuner_destroy(GTTuner *tuner);
void gt_tuner_push(GTTuner *tuner, const float *samples, int count);
bool gt_tuner_poll(GTTuner *tuner, int lockedString, GTReading *reading);
double gt_string_hz(int stringIndex);

// Render calls are single-writer. Control updates and visual state access are atomic.
typedef struct GTClock GTClock;
GTClock *gt_clock_create(double sampleRate, int bpm, int meter, int sound);
void gt_clock_destroy(GTClock *clock);
void gt_clock_configure(GTClock *clock, int bpm, int meter, int sound);
void gt_clock_render(GTClock *clock, float *out, int frameCount);
typedef struct {
    int beat;        // zero-based audible subdivision
    int meter;       // 0: 2/4, 1: 3/4, 2: 4/4, 3: 6/8
    int bpm;
    int sound;
    uint32_t serial; // increments once at each click onset
} GTBeat;
GTBeat gt_clock_state(const GTClock *clock);
#endif
