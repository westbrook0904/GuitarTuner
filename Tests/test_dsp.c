#include "GuitarDSP.h"
#include <assert.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const double tau = 6.283185307179586;
static double worstError;
static int tonesChecked;
static uint32_t randomState = 1;
static float noise(void) {
    randomState = randomState*1664525u + 1013904223u;
    return (float)((double)randomState / 2147483648.0 - 1.0);
}

static GTReading feed(GTTuner *t, double rate, double hz, double second, int lock, int kind, double seconds) {
    float buf[512];
    GTReading value = {0};
    for (int first = 0; first < (int)(seconds*rate); first += 512) {
        int count = (int)fmin(512, (int)(seconds*rate)-first);
        for (int j = 0; j < count; ++j) {
            double time = (first+j)/rate, phase = tau*hz*time;
            // Bright plucked note with a stronger second harmonic, a fourth partial and mild noise.
            double signal = (0.22*sin(phase)+0.42*sin(2*phase+0.3)+0.13*sin(4*phase+0.7))*exp(-1.2*time);
            if (kind == 1) signal = 0;
            if (kind == 2) signal = noise()*0.12;
            if (kind == 3) signal = 0.2*(sin(phase)+sin(tau*second*time));
            if (kind == 4) signal = 0.0002*sin(phase);
            if (kind == 0) signal += noise()*0.0012;
            buf[j] = (float)signal;
        }
        gt_tuner_push(t,buf,count);
        assert(gt_tuner_poll(t,lock,&value));
        if (kind == 0 && (first+count)/rate < 0.30) assert(value.state != 3);
    }
    return value;
}

static void pitchCases(void) {
    const double rates[] = {44100,48000,96000};
    for (int r = 0; r < 3; ++r) for (int i = 0; i < 6; ++i) for (int d = -20; d <= 20; d += 20) {
        GTTuner *t = gt_tuner_create(rates[r]); assert(t);
        double hz = gt_string_hz(i)*exp2(d/1200.0);
        GTReading v = feed(t,rates[r],hz,0,-1,0,0.75);
        double error = fabs(v.cents-d);
        if (v.stringIndex != i || error > 3 || v.state != (d<0 ? 1 : d>0 ? 4 : 3)) {
            fprintf(stderr,"rate %.0f string %d offset %d: measured %.2fHz %.2f cents state %d\n",
                    rates[r],i,d,v.frequency,v.cents,v.state); abort();
        }
        worstError = fmax(worstError,error); ++tonesChecked; gt_tuner_destroy(t);
    }
    GTTuner *t = gt_tuner_create(48000);
    GTReading v = feed(t,48000,110,0,0,0,0.7); assert(v.stringIndex == 0 && v.state == 4 && v.cents > 490);
    v = feed(t,48000,0,0,-1,1,0.35); assert(v.state == 0 && !v.frequency);
    v = feed(t,48000,110,0,-1,2,0.5); assert(v.state == 5);
    v = feed(t,48000,110,146.832,-1,3,0.5); assert(v.state == 5);
    v = feed(t,48000,110,0,-1,4,0.5); assert(v.state == 0);
    gt_tuner_destroy(t);
    assert(!gt_tuner_create(0));
}

static void runFiveMinutes(double rate, int bpm, int meter) {
    // Compare actual non-silent attack positions with ideal (fractional) sample positions.
    // Each synthesized sound begins with one zero sample at the start of the attack.
    GTClock *clock = gt_clock_create(rate,bpm,meter,0);
    const int total = (int)(rate*300), divisions = meter == 3 ? 3 : 1;
    const double spacing = 60.0*rate/(bpm*divisions);
    int found = 0, silence = 100000;
    float audio[509];
    for (int pos = 0; pos < total; pos += 509) {
        int count = (int)fmin(509,total-pos);
        gt_clock_render(clock,audio,count);
        for (int j = 0; j < count; ++j) {
            if (fabs(audio[j]) < 1e-8) { ++silence; continue; }
            if (silence > 32) {
                int expected = (int)llround(spacing*found) + 1;
                assert(abs(pos+j-expected) <= 1);
                ++found;
            }
            silence = 0;
        }
    }
    assert(found == bpm*5*divisions);
    assert(gt_clock_state(clock).serial == (unsigned)found);
    gt_clock_destroy(clock);
}

static void boundaries(void) {
    float block[8000];
    GTClock *c = gt_clock_create(8000,60,3,0);
    gt_clock_render(c,block,1);
    GTBeat beat = gt_clock_state(c);
    assert(beat.beat == 0 && beat.meter == 3);
    gt_clock_configure(c,120,1,2);
    gt_clock_render(c,block,2667);
    beat = gt_clock_state(c); assert(beat.beat == 1 && beat.bpm == 60 && beat.sound == 0 && beat.meter == 3);
    gt_clock_render(c,block,5333);
    beat = gt_clock_state(c); assert(beat.beat == 3 && beat.bpm == 120 && beat.sound == 2 && beat.meter == 3);
    gt_clock_render(c,block,4000);
    beat = gt_clock_state(c); assert(beat.beat == 0 && beat.meter == 1 && beat.serial == 7);
    gt_clock_destroy(c);

    double signatures[3];
    for (int voice=0; voice<3; ++voice) {
        c = gt_clock_create(8000,60,3,voice);
        double energy[6]={0}, weighted=0;
        int position=0;
        for (int i=0; i<6; ++i) {
            int end = (int)llround((i+1)*8000.0/3);
            gt_clock_render(c,block,end-position);
            for (int j=0; j<end-position; ++j) { energy[i] += block[j]*block[j]; weighted += block[j]*(j+1); }
            position = end;
        }
        assert(energy[0] > energy[3] && energy[3] > energy[1] && energy[1] > 0);
        signatures[voice]=weighted; gt_clock_destroy(c);
    }
    assert(fabs(signatures[0]-signatures[1])>1 && fabs(signatures[1]-signatures[2])>1);
}
int main(void) {
    pitchCases(); boundaries();
    const int tempi[] = {20,90,200};
    for (int t=0; t<3; ++t) for (int m=0; m<4; ++m) runFiveMinutes(44100,tempi[t],m);
    runFiveMinutes(48000,137,3);
    printf("%d pitch cases passed; maximum error %.3f cents. Silence, noise, mixed notes and lock passed.\n",tonesChecked,worstError);
    puts("13 five-minute renders passed (65 minutes), including onset positions, accents and live changes.");
    return 0;
}
