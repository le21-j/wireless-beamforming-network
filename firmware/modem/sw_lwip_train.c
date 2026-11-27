/* Generate or receive a train of fixed-size modem packets on the Pluto ARM.
 * Each UDP payload carries a run token and a sequence number. Only the first
 * delivery of a matching sequence contributes to the verified byte count. */
#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "lwip/init.h"
#include "lwip/ip.h"
#include "lwip/udp.h"

enum { APP=228, IP_BYTES=256, LIMIT=127 };
static unsigned char payloads[LIMIT][APP], seen[LIMIT];
static char token[17];
static int count, duplicates;
static ip_addr_t peer;
static FILE *output;
u32_t sys_now(void) {
    struct timespec t; clock_gettime(CLOCK_MONOTONIC,&t);
    return t.tv_sec*1000u+t.tv_nsec/1000000u;
}
static err_t emit(struct netif *net,struct pbuf *p,const ip4_addr_t *dest) {
    unsigned char ip[IP_BYTES];
    (void)net; (void)dest;
    if(p->tot_len!=sizeof ip || pbuf_copy_partial(p,ip,sizeof ip,0)!=sizeof ip) return ERR_BUF;
    return fwrite(ip,1,sizeof ip,output)==sizeof ip ? ERR_OK:ERR_IF;
}
static err_t setup(struct netif *n) {
    n->name[0]='r'; n->name[1]='f'; n->mtu=IP_BYTES; n->output=emit; return ERR_OK;
}
static void receive(void *arg,struct udp_pcb *u,struct pbuf *p,const ip_addr_t *source,u16_t port) {
    unsigned char b[APP];
    (void)arg; (void)u;
    if(ip_addr_cmp(source,&peer) && port==42001 && p->tot_len==APP &&
       pbuf_copy_partial(p,b,APP,0)==APP && !memcmp(b,token,16) && b[16]<count) {
        int seq=b[16];
        if(seen[seq]) duplicates++;
        else { memcpy(payloads[seq],b,APP); seen[seq]=1; }
    }
    pbuf_free(p);
}
int main(int argc,char **argv) {
    if(argc!=7 || strlen(argv[4])!=16) return 2;
    int tx=!strcmp(argv[1],"tx"), id=atoi(argv[2]);
    count=atoi(argv[3]);
    if((!tx && strcmp(argv[1],"rx")) || (id!=1 && id!=2) || count<1 || count>LIMIT) return 2;
    memcpy(token,argv[4],16);
    FILE *in=fopen(argv[5],"rb");
    output=fopen(argv[6],"wb");
    if(!in || !output) return 3;
    lwip_init();
    ip4_addr_t own,mask,gw;
    IP4_ADDR(&own,10,77,0,id); IP4_ADDR(&peer,10,77,0,3-id);
    IP4_ADDR(&mask,255,255,255,0); ip4_addr_set_zero(&gw);
    struct netif net={0};
    if(!netif_add(&net,&own,&mask,&gw,NULL,setup,ip_input)) return 4;
    netif_set_default(&net); netif_set_up(&net); netif_set_link_up(&net);
    struct udp_pcb *u=udp_new();
    if(!u || udp_bind(u,&own,tx?42001:42002)!=ERR_OK) return 5;
    udp_recv(u,receive,NULL);
    if(tx) {
        for(int i=0;i<count;i++) {
            unsigned char *b=payloads[i];
            if(fread(b,1,APP,in)!=APP) return 6;
            memcpy(b,token,16); b[16]=i;
            struct pbuf *p=pbuf_alloc(PBUF_TRANSPORT,APP,PBUF_RAM);
            if(!p || pbuf_take(p,b,APP)!=ERR_OK || udp_sendto(u,p,&peer,42002)!=ERR_OK) return 7;
            pbuf_free(p); seen[i]=1;
        }
    } else {
        unsigned char ip[IP_BYTES];
        size_t n;
        while((n=fread(ip,1,sizeof ip,in))!=0) {
            struct pbuf *p=pbuf_alloc(PBUF_RAW,IP_BYTES,PBUF_RAM);
            if(n!=IP_BYTES || !p || pbuf_take(p,ip,IP_BYTES)!=ERR_OK) return 8;
            if(net.input(p,&net)!=ERR_OK) return 8;
        }
    }
    int delivered=0;
    /* One file per sequence lets the controller compare SHA-256 even when
     * a packet is missing or decoded copies arrive out of order. */
    for(int i=0;i<count;i++) if(seen[i]) {
        char name[32]; snprintf(name,sizeof name,"app-%d.bin",i);
        FILE *f=fopen(name,"wb");
        if(!f || fwrite(payloads[i],1,APP,f)!=APP || fclose(f)) return 9;
        if(!tx && fwrite(payloads[i],1,APP,output)!=APP) return 9;
        delivered++;
    }
    printf("APPLICATION %d %d\n",delivered,duplicates);
    return ferror(in) || fclose(in) || fclose(output);
}
