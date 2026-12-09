# Hardware

What I found inside my unit:

| Part | Finding on the tested unit |
| --- | --- |
| Unit | Box-P2000 (Box-P260/P2000) |
| SoC | ArkMicro ARK1668 family, one ARM Cortex-A5 core, about 176 MiB of RAM visible to Linux |
| Flash | 128 MiB SLC NAND |
| Display output | 1280x480 |
| Video decoder | Hantro G1 (H.264) |
| GPU | Vivante GC300, 2D only |
| Wi-Fi | Realtek RTL8821CU on USB |
| Bluetooth | Realtek RTL8761B on a serial port |
| Vehicle interface | A separate GD32F105 MCU with its original firmware, linked over a serial port |
| Audio | I2S DAC and ADC; an optional ADAU1701 DSP controlled by the MCU |
| CarPlay authentication | The unit's own Apple authentication chip on I2C |
| Camera input | RN6752 video decoder |

Details and the evidence behind each line are in
[KERNEL_612.md](KERNEL_612.md) and
[vendor-system/SYSTEM.md](vendor-system/SYSTEM.md).
