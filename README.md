# Wireless beamforming network

This project uses two ADALM-Pluto software-defined radios to send network packets over the air. Each Pluto runs the open-source lwIP stack on its ARM processor and uses its Zynq FPGA to encode and decode radio frames.

The final demo adds a phased array to the transmitting Pluto. Programmable phase shifters steer the signal, and the second Pluto receives it through a conventional antenna. The team will use the dashboard to compare packet delivery and received signal quality across beam settings.

```text
         Pluto A                                      Pluto B
lwIP → FPGA modem → transmit array  ···→  receive antenna → FPGA modem → lwIP
```

## Demo progress

| Stage | Status | What it covers |
| --- | --- | --- |
| M1 · Pluto network bring-up | Complete | Both Plutos answered pings and echoed UDP payloads over USB Ethernet. [Bring-up guide](docs/bringup/sw_m1_team_review.md) |
| M2 · Fixed-antenna modem | Complete | The Plutos exchanged lwIP UDP payloads over the air in both directions at 2.450 GHz and 5 MS/s. The recorded sweep verified 940 of 944 payloads. The 127-packet bursts averaged 25.5 kbit/s in each direction, including bench-control time. [Radio test results](https://github.com/le21-j/wireless-beamforming-network/issues/23) |
| M3 · Beamforming demo | In progress | Build the transmit array and its phase control, calibrate the beam settings, then repeat the packet test and compare results across beams. [Remaining issues in work order](https://github.com/le21-j/wireless-beamforming-network/issues?q=is%3Aissue+is%3Aopen+sort%3Acreated-asc) |

## Repository guide

| Directory | What it contains |
| --- | --- |
| [`firmware/net/lwip_ethernet/`](firmware/net/lwip_ethernet/) | The lwIP endpoint for testing PC-to-Pluto connectivity over USB Ethernet. |
| [`firmware/modem/`](firmware/modem/) and [`firmware/radio/`](firmware/radio/) | The ARM modem driver, UDP packet handling, receive alignment, and RF burst playback and capture. |
| [`fpga/`](fpga/) | The OFDM transmitter and receiver, convolutional FEC and Viterbi decoding, CRC checking, and the AXI-Lite interface used by the ARM. |
| [`dashboard/`](dashboard/) | The browser monitor for TX and RX waveforms, estimated Es/N₀, channel response, packet delivery, and goodput. |
| [`docs/`](docs/) | Bring-up notes, references, and project documentation. |
