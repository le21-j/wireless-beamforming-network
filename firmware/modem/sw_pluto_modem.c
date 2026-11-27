/* Buffered Pluto modem driver. Linux IIO moves the RF samples separately.
 * TX reads bytes from lwIP and collects the FPGA waveform. RX submits
 * corrected ADC samples, then returns the FPGA's CRC-checked packet. */
#define _FILE_OFFSET_BITS 64
#include "sw_pluto_capture.h"
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

enum { ID, RESET, STATUS, TX_BYTE, TX_SAMPLE, RX_SAMPLE, RX_BYTE };
enum { TX_READY=1, TX_VALID=2, RX_READY=4, RX_VALID=8, RESULT=16, CRC_OK=32 };
static volatile uint32_t *regs;
static void fail(const char *why) { fprintf(stderr,"%s\n",why); exit(1); }
static double now(void) {
    struct timespec ts;
    if(clock_gettime(CLOCK_MONOTONIC,&ts)) fail("clock_gettime failed");
    return ts.tv_sec+ts.tv_nsec*1e-9;
}
static unsigned wait_for(unsigned mask) {
    unsigned first=regs[STATUS];
    if(first & mask) return first;
    double deadline=now()+2;
    for (;;) {
        unsigned status=regs[STATUS];
        if(status & mask) return status;
        if(now()>deadline) fail("FPGA handshake timed out");
    }
}
static void reset(void) { regs[RESET]=1; (void)regs[RESET]; regs[RESET]=0; (void)regs[RESET]; }
static void encode(const unsigned char *ip,uint32_t *iq) {
    reset();
    for(int n=0;n<256;n++) { wait_for(TX_READY); regs[TX_BYTE]=ip[n]; }
    for(int n=0;n<FRAME_IQ;n++) { wait_for(TX_VALID); iq[n]=regs[TX_SAMPLE]; }
}
static int decode(const uint32_t *iq,void *context) {
    unsigned char *ip=context;
    reset();
    for(int n=0;n<FRAME_IQ;n++) { wait_for(RX_READY); regs[RX_SAMPLE]=iq[n]; }
    for(int n=0;n<256;n++) {
        unsigned status=wait_for(RX_VALID|RESULT);
        if(!(status&RX_VALID)) return 0;
        ip[n]=regs[RX_BYTE];
    }
    return (wait_for(RESULT)&CRC_OK)!=0;
}
static int store_decoded(const uint32_t *iq,void *context) {
    unsigned char packet[256];
    if(!decode(iq,packet)) return 0;
    if(fwrite(packet,1,sizeof packet,(FILE *)context)!=sizeof packet) fail("Cannot write decoded packet");
    return 1;
}
static void train(int sending,const char *input,const char *output,int stride,int period,uint32_t *iq) {
    if(stride<FRAME_IQ || stride>8192) fail("Frame spacing must be 7200..8192 samples");
    FILE *in=fopen(input,"rb"), *out=fopen(output,"wb");
    if(!in || !out) fail("Cannot open train files");
    double start=now();
    int count=0;
    if(sending) {
        unsigned char packet[256];
        size_t bytes;
        while((bytes=fread(packet,1,sizeof packet,in))!=0) {
            if(bytes!=sizeof packet) fail("Partial IP packet");
            encode(packet,iq);
            if(count==0) {
                for(int part=0;part<2;part++) {
                    printf(part ? "TXQ" : "TXI");
                    for(int n=96;n<160;n++) printf(" %d",(int16_t)(iq[n]>>(16*part)));
                    puts("");
                }
            }
            if(fwrite(iq,sizeof(*iq),stride,out)!=(size_t)stride) fail("Cannot write waveform");
            count++;
        }
    } else {
        if(fseek(in,0,SEEK_END)) fail("Cannot size capture");
        long bytes=ftell(in);
        if(bytes<(long)(CAPTURE_IQ*4) || bytes>(long)(MAX_CAPTURE_IQ*4) || bytes%256) fail("Invalid capture size");
        rewind(in);
        if(fread(iq,1,bytes,in)!=(size_t)bytes) fail("Incomplete capture");
        count=sw_find_train(iq,(int)(bytes/4),stride,period,store_decoded,out);
    }
    if(ferror(in) || fclose(in) || fclose(out)) fail("Train file I/O failed");
    printf("SERVICE %d %.3f\n",count,1000*(now()-start));
    if(!count) exit(3);
}
static void read_exact(const char *path,void *bytes,size_t size) {
    FILE *f=fopen(path,"rb");
    if(!f || fread(bytes,1,size,f)!=size || fgetc(f)!=EOF || ferror(f)) fail("Invalid input file length");
    fclose(f);
}
static void write_exact(const char *path,const void *bytes,size_t size) {
    FILE *f=fopen(path,"wb");
    if(!f || fwrite(bytes,1,size,f)!=size || fclose(f)) fail("Cannot write output");
}
int main(int argc,char **argv) {
    static uint32_t iq[MAX_CAPTURE_IQ];
    unsigned char packet[256];
    int lock=open("/tmp/pluto-modem.lock",O_CREAT|O_RDWR,0600);
    if(lock<0 || flock(lock,LOCK_EX|LOCK_NB)) fail("Modem port already in use");
    int fd=open("/dev/mem",O_RDWR|O_SYNC);
    if(fd<0) fail("Cannot open modem registers");
    regs=mmap(NULL,4096,PROT_READ|PROT_WRITE,MAP_SHARED,fd,0x7c480000);
    if(regs==MAP_FAILED || regs[ID]!=0x4d315246) fail("Modem ID missing");
    if(argc==1) {
        unsigned char recovered[256];
        for(int n=0;n<256;n++) packet[n]=(unsigned char)(73*n+19);
        encode(packet,iq);
        if(!decode(iq,recovered) || memcmp(packet,recovered,256)) fail("Digital loopback failed");
        puts("PASS M1RF FPGA TX/RX 256 bytes 7200 samples CRC32");
    } else if(argc==4 && !strcmp(argv[1],"tx")) {
        read_exact(argv[2],packet,sizeof packet); encode(packet,iq);
        write_exact(argv[3],iq,8192*sizeof(*iq));
        puts("FPGA TX 256 bytes 7200 samples");
    } else if(argc==4 && !strcmp(argv[1],"rx")) {
        read_exact(argv[2],iq,CAPTURE_IQ*sizeof(*iq));
        if(!sw_find_frame(iq,decode,packet)) { puts("No FPGA CRC-valid frame"); return 3; }
        write_exact(argv[3],packet,sizeof packet);
        puts("FPGA RX 256 bytes CRC32 passed");
    } else if((argc==5 || argc==6) && (!strcmp(argv[1],"tx-train") || !strcmp(argv[1],"rx-train"))) {
        train(!strcmp(argv[1],"tx-train"),argv[2],argv[3],atoi(argv[4]),argc==6?atoi(argv[5]):0,iq);
    } else fail("Usage: sw_pluto_modem [tx|rx input output] or [tx-train|rx-train input output stride]");
    return 0;
}
