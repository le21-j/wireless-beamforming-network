/* Burst acquisition on Pluto's ARM. The FPGA receives one aligned frame.
 * Only the public training and pilot tones are used for synchronization. */
#include "sw_pluto_capture.h"
#include <complex.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>

enum { FFT = 64, SYMBOL = 80, SYMBOLS = FRAME_IQ / SYMBOL };
static const double tau = 6.283185307179586;
static const int pilots[] = {-19,-6,6,19};
static int training(int k) { return (UINT64_C(0xd9ac793b2c5e760d) >> (k & 63)) & 1 ? -1 : 1; }
static double complex rotation(double angle) { return cos(angle) + I*sin(angle); }
static double power(double complex x) { return creal(x)*creal(x) + cimag(x)*cimag(x); }
static double phase_lag(const double complex *x, int n, int lag) {
    double complex sum = 0;
    for (int i=0; i<n; i++) sum += conj(x[i])*x[i+lag];
    return carg(sum)/lag;
}
static int16_t quantize(double x) { return (int16_t)lrint(fmax(-32768,fmin(32767,x))); }

static double align_frame(const double complex *x, uint32_t *output) {
    double coarse = phase_lag(x+16,48,16), fine = phase_lag(x+96,64,80);
    double omega = fine + nearbyint((coarse-fine)*80/tau)*tau/80;
    double complex h[4]={0}, phase=1, step=rotation(-omega), tones[4][FFT];
    for (int k=0;k<4;k++)
        for (int n=0;n<FFT;n++) tones[k][n]=rotation(-tau*pilots[k]*n/FFT);
    for (int s=0;s<SYMBOLS;s++) {
        double complex block[SYMBOL], common=0;
        for (int n=0;n<SYMBOL;n++) { block[n]=x[s*SYMBOL+n]*phase; phase*=step; }
        for (int k=0;k<4;k++) {
            double complex bin=0;
            for (int n=0;n<FFT;n++) bin+=block[16+n]*tones[k][n];
            if (s==1 || s==2) h[k]+=bin*training(pilots[k]);
            if (s>=3) common+=bin*conj(h[k]);
        }
        double complex correction=s>=3 ? rotation(-carg(common)) : 1;
        for (int n=0;n<SYMBOL;n++) {
            double complex v=block[n]*correction;
            output[s*SYMBOL+n]=(uint16_t)quantize(creal(v)) | ((uint32_t)(uint16_t)quantize(cimag(v))<<16);
        }
    }
    return omega*5e6/tau;
}

/* Diagnostic measurements from the received ADC buffer. Subcarrier power is
 * relative to the strongest training tone. Es/N0 uses the difference of the
 * two independent training observations, after carrier correction. */
static void telemetry(const double complex *x, int start, double cfo) {
    for(int part=0;part<2;part++) {
        printf(part ? "RXQ" : "RXI");
        for(int n=96;n<160;n++) {
            double complex sample=x[start+n];
            printf(" %.0f",part ? cimag(sample) : creal(sample));
        }
        puts("");
    }
    double sig=0, noise=0, gain[52], strongest=0;
    int index=0;
    for(int k=-26;k<=26;k++) if(k) {
        double complex a=0,b=0;
        for(int n=0;n<FFT;n++) {
            double complex tone=rotation(-tau*k*n/FFT);
            int j=96+n;
            a+=x[start+j]*rotation(-tau*cfo*j/5e6)*tone;
            b+=x[start+j+80]*rotation(-tau*cfo*(j+80)/5e6)*tone;
        }
        gain[index]=power((a+b)/2);
        sig+=gain[index]; strongest=fmax(strongest,gain[index++]);
        noise+=power(a-b)/2;
    }
    if(noise>0 && sig>noise/2) printf("ESNO %.2f\n",10*log10((sig-noise/2)/noise));
    printf("CHANNEL");
    for(int i=0;i<index;i++) printf(" %.1f",10*log10(fmax(gain[i],1e-20)/fmax(strongest,1e-20)));
    puts("");
}
static void envelope(const double complex *x,int samples) {
    printf("ENVELOPE");
    for(int i=0;i<samples;i+=samples/64) {
        double sum=0; for(int j=i;j<i+samples/64;j++) sum+=power(x[j]);
        printf(" %.1f",10*log10(fmax(sum/(samples/64),1e-12)/(2048.0*2048.0)));
    }
    puts("");
}

static double training_score(const double complex *x,const double complex *ref,double energy) {
    double sum=0,window=0;
    for(int part=0;part<FFT;part+=16) {
        double complex dot=0;
        for(int n=part;n<part+16;n++) { dot+=x[n]*conj(ref[n]); window+=power(x[n]); }
        sum+=cabs(dot);
    }
    return sum/sqrt(fmax(1,window)*energy);
}

static int search_capture(const uint32_t *raw, int samples, int stride, int period, capture_decoder decode, void *context) {
    /* Work buffers live in userspace RAM. Score short sections separately so
     * carrier offset cannot cancel a whole training symbol's correlation. */
    static double complex x[MAX_CAPTURE_IQ];
    static double score[MAX_CAPTURE_IQ];
    static uint32_t frame[FRAME_IQ];
    double complex ref[FFT]={0}, mean=0;
    double energy=0;
    for (int n=0;n<samples;n++) {
        x[n]=(int16_t)raw[n]+I*(int16_t)(raw[n]>>16);
        mean+=x[n];
    }
    mean/=samples;
    for (int n=0;n<samples;n++) x[n]-=mean;
    if(stride) envelope(x,samples);
    for (int n=0;n<FFT;n++) {
        for (int k=-26;k<=26;k++) if(k) ref[n]+=training(k)*rotation(tau*k*n/FFT);
        energy+=power(ref[n]);
    }
    /* Start with one period of the train, then try the rest on a miss.
     * A rolling 16-sample repetition check gates the expensive matched filter.
     * Score the first long training symbol, 96 samples after a possible start. */
    int count=samples-FRAME_IQ+1;
    double complex lag=0;
    double ea=0,eb=0;
    for(int n=16;n<64;n++) {
        lag+=conj(x[n])*x[n+16]; ea+=power(x[n]); eb+=power(x[n+16]);
    }
    int anchor=-1;
    for(int pass=0;pass<(stride ? 2 : 3) && anchor<0;pass++) {
        int first_period=stride ? stride : 8192;
        int begin=pass==1 ? first_period : 0;
        int end=pass ? count : first_period;
        if(end>count) end=count;
        for(int p=begin;p<end;p++) {
            /* The original single-frame mode also accepts a weak first
             * preamble when either long training symbol is still visible. */
            if(pass==2) {
                score[p]=fmax(training_score(x+p+96,ref,energy),training_score(x+p+176,ref,energy));
                continue;
            }
            score[p]=0;
            if(power(lag)>0.12*ea*eb && ea>1 && eb>1)
                score[p]=training_score(x+p+96,ref,energy);
            lag+=conj(x[p+64])*x[p+80]-conj(x[p+16])*x[p+32];
            ea+=power(x[p+64])-power(x[p+16]); eb+=power(x[p+80])-power(x[p+32]);
        }
        for(int attempt=0;begin<end && attempt<100;attempt++) {
            int peak=begin;
            for(int p=begin+1;p<end;p++) if(score[p]>score[peak]) peak=p;
            if(score[peak]<0.50) break;
            double cfo=align_frame(x+peak,frame);
            if(decode(frame,context)) {
                printf("Frame start=%d score=%.3f CFO_Hz=%.1f\n",peak,score[peak],cfo);
                if(!stride) return 1;
                telemetry(x,peak,cfo);
                anchor=peak; break;
            }
            score[peak]=0;
        }
    }
    if(anchor<0) return 0;
    unsigned char recovered[128]={0};
    int valid=1, total=1, skipped=0;
    if(period) recovered[anchor/stride%period]=1;
    for(int p=anchor%stride;p<count;p+=stride) if(p!=anchor) {
        int slot=period ? p/stride%period : 0;
        if(period && recovered[slot]) { skipped++; continue; }
        /* Independent sample clocks can slip several samples across a long
         * train. Find the training peak locally for each predicted frame. */
        int best=p;
        double strength=0;
        for(int j=p-16;j<=p+16;j++) if(j>=0 && j<count) {
            double match=training_score(x+j+96,ref,energy);
            if(match>strength) { strength=match; best=j; }
        }
        int early=best>=3 ? best-3 : best;
        align_frame(x+early,frame);
        int ok=decode(frame,context);
        if(!ok && early!=best) { align_frame(x+best,frame); ok=decode(frame,context); }
        if(ok && period) recovered[slot]=1;
        valid+=!!ok; total++;
    }
    printf("SLOTS %d %d\n",valid,total);
    printf("SKIPPED %d\n",skipped);
    return valid;
}
int sw_find_frame(const uint32_t raw[CAPTURE_IQ],capture_decoder decode,void *context) {
    return search_capture(raw,CAPTURE_IQ,0,0,decode,context);
}
int sw_find_train(const uint32_t *raw,int samples,int stride,int period,capture_decoder decode,void *context) {
    if(samples<CAPTURE_IQ || samples>MAX_CAPTURE_IQ || samples%64 || stride<FRAME_IQ || stride>8192) return 0;
    if(period<0 || period>127) return 0;
    return search_capture(raw,samples,stride,period,decode,context);
}
