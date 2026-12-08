# Call microphone sounded "a bit sharp" to the far end

Offline study, 2026-11-24. Nothing here was run on the unit. Labels: **[V]** verified (path:line or command),
**[I]** inference, **[U]** needs the unit. The unit was in a wireless CarPlay call: telephony stream, Opus,
`audioLatencyMs` 80, SETUP format `0x10000000`; received audio was fine; no echo canceller, noise suppression
or gain control ran (the echo-canceller work is separate).

## 1. What the microphone path is

| Stage | What it does | Evidence |
| --- | --- | --- |
| Format `0x10000000` | `OPUS_16K`: **16 kHz mono Opus**, 20 ms packets, **48 kbit/s** (`mic_rate <= 24000` gives 48000) | [V] `.local/mrlivi/native/crates/livi-cp/src/stack.rs:71`, `stack/setup.rs:288-300` |
| Capture block | I2S slave on 0xE8200000, 16-bit stereo words, bit/frame clock from the external side, MCLK from our NCO (`mclk = 256 fs`). **Left channel carries the microphone, right channel is silent** (RMS under 1). 5 s at 16 kHz finished on time, so the data rate follows the requested rate | [V] `docs/KERNEL_612.md:184`, `kernel-boot/k612/src/sound-arkmicro/ark1668_i2s.c:195-199` |
| Capture codec | Stub with no register access (stock "cs4334" was all no-ops as well) | [V] `ark1668-sdadc-codec.c:1-10` |
| **ADCR0** | The driver writes `0x1ff` ("max gain + mic enhance") at every capture start. This is the 4.19 driver's behaviour; **stock 3.4 never wrote ADCR0**. Which bits are gain, filter and enhance is not documented here; only `BIT(8)` = mic enhance is named | [V] `ark1668_i2s.c:53-55,147-149`, `ark1668_i2s.h:76-77`, `audio-port.md:230-231` |
| `ark_adc` node | 48 kHz S16 stereo, period 1024; no capture control exists in the mixer | [V] `rootfs/files/etc/pipewire/pipewire.conf.d/50-p2000-ark.conf` |
| 48 kHz stereo to 16 kHz mono | **Done by pipewire-pulse**, not by LIVI: `pulsesrc` negotiates 16 kHz mono itself and LIVI's `audioresample` passes through. pipewire-pulse runs at its default `resample.quality = 4` (the proposal to lower it is "not applied") | [V] `livi-audio-cpu.md:46-48,100-109`; no `resample.quality` in `rootfs/files/etc/pipewire` |
| Opus | `opusenc bitrate=48000 frame-size=20 complexity=2` (launcher), `audio-type` generic, bandwidth auto | [V] `uplink.rs:70-95`, `openp2000-carplay:92` |
| Stock 3.4 (good calls) | ALSA capture at 16 kHz, 2 channels, then **HPF, legacy WebRTC AEC, NS (High) and an AGC that targets a -2 dBFS peak** (7 dB compression, limiter) before the phone callback | [V] `audio-port.md:176`, `docs/vendor-system/SYSTEM.md:59-78` |

So the stock call sent a loud (-2 dBFS peak), high-passed, noise-suppressed signal; ours sends whatever the SAR/I2S
capture gives: a measured speech peak of about +-2700 (-22 dBFS) in the 16 kHz test, **less once the stereo-to-mono
average halves it**, with no filtering at all [V `docs/KERNEL_612.md:184`, I].

## 2. Offline measurements (this session)

Scripts: `call-mic/run-uplink-sim.sh` (+ `mksrc.py`, `analyse.py`); GStreamer 1.26.2 armhf (`p2000-audio-bench:0.2`) and
PipeWire 1.4.2 armhf `spa-resample` (`p2000-aec3-pwtest:0.1`). Source: macOS `say` speech with sibilants, 48 kHz, left channel
only, right channel zero, a little white noise. Band levels in dB relative to the 100 Hz to 8 kHz total (higher = brighter).

| Variant | 4-6 kHz | 6-8 kHz | 4-8 kHz / below 2 kHz |
| --- | --- | --- | --- |
| ideal 16 kHz reference | -19.8 | -17.9 | -15.5 dB |
| PipeWire resampler q4 (**the unit's setting**) | -19.7 | -22.7 | -17.8 dB |
| PipeWire q2 / q0 | -20.5 / -27.1 | -32.1 / -46.6 | -20.1 / -27.0 dB |
| GStreamer `audioresample` q4 / q1 | -19.7 / -19.9 | -19.4 / -23.7 | -16.4 / -18.3 dB |
| Opus 48 kbit/s complexity 2 generic (**the unit's setting**), after q4 | -19.7 | -19.4 | -16.4 dB (identical to the resampler alone) |
| complexity 5 / 10 generic | -19.8 / -21.2 | -19.4 / -21.1 | -16.4 / -18.0 dB |
| complexity 2 / 5 / 10, `audio-type=voice` | -20.8 / -21.0 / -21.2 | -20.7 / -21.1 / -21.1 | -17.6 / -17.9 / -18.0 dB |

Alias test (tones at 10.5, 13, 17, 20 kHz in 48 kHz, strongest component after the 16 kHz conversion): GStreamer q4 -75 to -84 dB,
q0 -59 to -78 dB; **PipeWire's resampler leaves nothing above digital silence (below -96 dB) at any quality**.
Stereo-to-mono: GStreamer's default downmix of a left-only pair is **exactly -6.02 dB** (`audioconvert`, measured).

Cost (libopus 16 kHz mono 48 kbit/s, measured earlier `livi-audio-cpu.md:202-206`): complexity 10 38.3 M, 2 13.1 M, 0 9.9 M,
`audio-type=voice` at complexity 2 39 M. My emulated timings give the same order (complexity 5 = 1.6 times complexity 2,
10 = 2.7 times; voice at 2 = 1.5 times; qemu, ratios only).

Conclusion [V]: **neither the resampling nor the Opus settings add brightness or aliasing.** The resampler at q4 rolls off the
top 1.5 octave slightly (6-8 kHz down 4.8 dB, duller, not sharper); complexity 2 CELT is spectrally transparent at 48 kbit/s.
The cause is upstream of the software chain, or is the absence of what stock had.

## 3. Ranked candidate causes and switches

### C1. Weak, unprocessed, noisy signal reaching a phone that applies its own gain  [I, U]

The far end is an iPhone: it normalises a quiet uplink, which lifts hiss and the 4-8 kHz noise of a cheap capture path
(a "sharp", hissy, sibilant impression). Our signal is quiet (-22 dBFS peak before the -6 dB average; the converter's resolution is unknown), has no high-pass or noise suppression, and stock sent -2 dBFS peak after AGC.
Evidence is circumstantial: no recording of the uplink exists yet.

Switches (in this order, one at a time; all reversible):

1. **S1 left channel alone, +6 dB.** Fork patch `patches-proposed/mic-0001-uplink-left-channel-and-gain.patch`
   (tested, needs the livi binaries rebuilt, no kernel rebuild): `LIVI_UPLINK_MIC_CHANNEL=left`, then
   `LIVI_UPLINK_MIC_GAIN=2.0` (linear; `volume` element). Env lines are in `carplay.env.example`, commented.
   Without a rebuild: run S1b.
   **S1b** PipeWire filter-chain source `p2000_mic` that takes FL only: `rootfs/files/etc/pipewire/pipewire.conf.d/60-p2000-mic-left.conf.example`
   (inert; loads in PipeWire 1.4.2 in the armhf container, [V]; whether `stream.dont-remix` links only FL on the real stereo
   node is [U]). Use with `"audioInputDevice": "p2000_mic"`. Cost [I] 1-2 % of the core plus 21 ms. Note: `pw-cli load-module`
   loads the module **inside the pw-cli process**, so it is gone when pw-cli exits (container test); load it from a conf.d file,
   or from a long-lived `pipewire -c file` as `audio/aec3-spa/call-aec` does.
   Interim without any rebuild: `pactl set-source-volume ark_adc 200%` (software gain in pipewire-pulse; check clipping with the probe).
2. **S2 gain in the converter (ADCR0).** The driver sets `0x1ff`; stock left it alone. Try, while capturing, with the probe
   below (`ADCR0_SWEEP=1`): `0x0ff` (mic enhance off), `0x100`, `0x000`. If the signal is cleaner or louder at another value, set it
   with the module parameter `adcr0` (now `0644`, read at each capture start: `echo 255 > /sys/module/snd_soc_ark1668_i2s/parameters/adcr0`;
   **needs a kernel rebuild** to ship the permission change; `-1` = leave as stock exists already). Driver change in this tree:
   `ark1668_i2s.c` permission only, default unchanged.
3. **S3 high-pass and shelf.** In S1b raise the `hs` node's `Gain` to -3 or -4 (dB, high shelf at 4 kHz) and add a 100 Hz
   high-pass (`bq_highpass` node, `Freq = 100`). This only tames the symptom. A real noise suppressor belongs to the
   echo-canceller work (AEC3 + NS), which will change the level picture anyway; test C1 on the raw path first.

### C2. ADCR0 = 0x1ff (max gain + mic enhance) distorting or boosting HF  [I, U]

Stock never wrote the register. A maximum analogue gain with "mic enhance" can clip loud syllables, add third-order distortion
(harsh, "sharp") or amplify the converter's HF noise. The 16 kHz capture test peaked at only -22 dBFS, so hard clipping is not
shown; compression or distortion in the front end is unknown. Switch: S2 above. The probe prints peak, clipped-sample count and distinct sample values,
which separates clipping (many samples at 32767), low resolution (few distinct values) and noise.

### C3. The microphone and cabin themselves  [I]

The stock path had the same capsule and cabin, but a high-pass at least (and AGC). A cardioid/electret capsule near the roof
has a rising response above 3 kHz. If the probe shows a speech spectrum with a bump at 3-6 kHz and a clean noise floor, this is the cause and
S3's shelf is the fix.

### C4. Wrong or drifting sample rate (pitch up = "sharp" in the musical sense)  [I, U]

Capture is an I2S slave on an external clock (`audio-port.md:180-183`). The 16 kHz test finished on time (79 interrupts, 160,000 samples in
5 s [V `docs/KERNEL_612.md:184`]), so the data rate matched at 16 kHz. At 48 kHz the rate was never checked against a known frequency, and the
user's own-voice playback did not compare pitch. Check with the probe: play a 1 kHz tone from the speaker (the DAC runs at 48 kHz) while
recording; the capture should measure 1000 Hz. Anything off by more than 0.5 % points to a clock problem.

### C5. Opus settings  [V cleared]

Complexity 2 generic CELT is transparent (section 2). `audio-type=voice` or higher complexity do not make it brighter; they make it
slightly duller and cost 1.5 to 3 times the CPU (14 % of the core today). Only if the raw capture sounds clean and the
encoded call still harsh: `LIVI_UPLINK_OPUS_ARGS=complexity=5 audio-type=voice` (the line is in `carplay.env.example`; later `env` assignment wins over the launcher's
`complexity=2`). Not recommended on the single A5 with 60 fps video.

### C6. Resampling  [V cleared]

No aliasing in either resampler (section 2). Leave `resample.quality` at 4. The proposal `resample.quality = 2`
(`livi-audio-cpu.md:100-109`) would cut the 6-8 kHz band by 14 dB (4 kHz telephone-like top): it makes the sound duller, not cleaner;
only as a deliberate tone control.

### Rate of the capture node (low priority)

Stock captured at 16 kHz in hardware; we capture at 48 kHz and convert in software. The software path is clean (above), but the
external converter's own decimation at 16 kHz is untested: `audio.rate = 16000` on `ark_adc` would run the hardware at 16 kHz
(NCO and DMA already proven at 16 kHz). Costs a second conversion in the graph; try only after C1 to C4.

## 4. Diagnostic for the unit (needs the user's go-ahead; nothing has been run)

Everything is a RAM file, no change to the running call stack except the optional register sweep. Run with no call active.

```sh
# on the unit (stick root, PipeWire up). Needs the user's go-ahead.
sh unit-capture-probe.sh              # records /run/mic-probe/mic-1-silence.wav (6 s) and mic-2-speech.wav (10 s) from ark_adc, 48 kHz stereo
ADCR0_SWEEP=1 sh unit-capture-probe.sh   # same, then 3 more 10 s recordings with ADCR0 rewritten to 0x0ff, 0x100, 0x000 (restores 0x1ff). Writes a register.
# tone check for C4 (plays through the car speakers; needs the user's go-ahead):
#   gst-launch-1.0 audiotestsrc freq=1000 volume=0.1 num-buffers=480 ! audioconvert ! audioresample ! pulsesink &
#   pw-record --target ark_adc --rate 48000 --channels 2 --format s16 /run/mic-probe/mic-4-tone.wav   # 6 s, then Ctrl-C
# copy /run/mic-probe/*.wav to the Mac with the operator's usual ssh/scp (ssh/config, pinned host key)
# on the Mac:
python3 -I analyse-capture.py mic-*.wav
```

Files: `call-mic/unit-capture-probe.sh`, `call-mic/analyse-capture.py` (numpy + scipy). It prints per channel: peak, RMS, DC,
clipped samples, distinct values; L/R correlation; band levels from below 100 Hz to 24 kHz; 50/100 Hz hum; spectral centroid and
4-8 kHz share; frame floor against speech level. What to read: right channel really silent? left peak below -3 dBFS? 12-24 kHz energy
(unfiltered converter noise that the resampler then folds out); centroid above about 900 Hz or a 4-8 kHz share over 10 % points
to C2/C3; for C4 the tone's peak frequency.

## 5. Files

- `kernel-boot/k612/research/call-mic-sharp.md` (this note)
- `kernel-boot/k612/research/call-mic/{run-uplink-sim.sh,mksrc.py,analyse.py,unit-capture-probe.sh,analyse-capture.py}`
- `kernel-boot/k612/research/patches-proposed/mic-0001-uplink-left-channel-and-gain.patch` (fork f0b13f40; `livi-audio` lib tests 54 pass; `platform/p2000/build.sh tests` passes)
- `kernel-boot/k612/rootfs/files/etc/pipewire/pipewire.conf.d/60-p2000-mic-left.conf.example` (inert)
- `kernel-boot/k612/rootfs/files/etc/openp2000/carplay.env.example` (commented trials)
- `kernel-boot/k612/src/sound-arkmicro/ark1668_i2s.c` (`adcr0` parameter permission `0644`; default unchanged; needs a kernel rebuild)
