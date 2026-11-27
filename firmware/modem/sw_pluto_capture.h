#ifndef SW_PLUTO_CAPTURE_H
#define SW_PLUTO_CAPTURE_H
#include <stdint.h>
enum { FRAME_IQ = 7200, CAPTURE_IQ = 65536, MAX_CAPTURE_IQ = 2097152 };
/* Return true when the FPGA accepts a candidate and its CRC passes. */
typedef int (*capture_decoder)(const uint32_t samples[FRAME_IQ], void *context);
int sw_find_frame(const uint32_t capture[CAPTURE_IQ], capture_decoder decode, void *context);
/* Frames in a benchmark train have the given spacing in complex samples. */
int sw_find_train(const uint32_t *capture, int samples, int stride, int period, capture_decoder decode, void *context);
#endif
