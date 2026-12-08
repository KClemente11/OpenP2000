#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
"""Fold an insn-profile dump into functions and cost groups.
usage: symbolize.py NM_FILE PROFILE [--top N] [--json]
NM_FILE is `nm -n -S -C --defined-only` of the static bench binary."""
import bisect, json, re, sys

GROUPS = [  # first match wins; applied to the demangled function name
    ("aec3: delay estimation (matched filters, decimator)", r"MatchedFilter|matched_filter|Decimator|EchoPathDelayEstimator|RenderDelayController|ClockdriftDetector|AlignmentMixer|LagAggregator"),
    ("aec3: linear filters (refined+coarse FIR, update gains)", r"AdaptiveFirFilter|adaptive_fir|aec3::ApplyFilter|aec3::AdaptPartitions|ComputeFrequencyResponse|ComputeErl|Subtractor|RefinedFilterUpdateGain|CoarseFilterUpdateGain|PredictionError|FilterAnalyzer|SubtractorOutput"),
    ("aec3: FFT (Ooura 128)", r"OouraFft|_128|Aec3Fft|FftData"),
    ("aec3: suppressor, residual echo, ERLE, comfort noise, state", r"SuppressionGain|SuppressionFilter|ResidualEcho|Erle|ErlEstimator|ComfortNoise|AecState|EchoAudibility|Stationarity|ReverbModel|ReverbDecay|ReverbFrequency|EchoRemover|NearendDetector|RenderSignalAnalyzer|SpectrumBuffer|FftBuffer|BlockBuffer|RenderDelayBuffer|RenderBuffer|BlockProcessor|EchoCanceller3|BlockFramer|FrameBlocker|aec3::|TransparentMode|SignalDependentErle|FullBandErle|SubbandErle|DominantNearend|CascadedBiQuad|MovingAverage|DownsampledRenderBuffer|ApiCallJitter|AvgRenderReverb"),
    ("aecm", r"Aecm|WebRtcSpl_|DelayEstimator|BinarySpectrum|BinaryDelay|WebRtc_.*Delay|RingBuffer|WebRtc_.*Buffer|MeanEstimator|SoftResetBinary"),
    ("ns (incl. Ooura 256 FFT)", r"NoiseSuppressor|NoiseEstimator|QuantileNoise|SignalModel|SpeechProbability|WienerFilter|PriorSignalModel|NrFft|Histograms|SuppressionParams|fft4g|rdft|cftfsub|ns::|LogApproximation|ExpApproximation|PowApproximation|SqrtFastApproximation|ComputeSnr|makewt|makect|cft1st|cftmdl|bitrv2|rftfsub|rftbsub"),
    ("agc2: voice detector (RNN, pitch, resampler, pffft)", r"rnn_vad|RnnVad|VoiceActivityDetector|pffft|Pffft|PushSincResampler|SincResampler|PushResampler|Resampler|rnnoise|GatedRecurrent|FullyConnected|Convolve"),
    ("agc2: level estimation, gain, limiter", r"GainController2|Limiter|GainApplier|FixedDigitalLevel|InterpolatedGainCurve|AdaptiveDigitalGain|SpeechLevelEstimator|NoiseLevelEstimator|NoiseFloor|SaturationProtector|agc2|ComputeAudioLevels|GainCurve"),
    ("hpf", r"HighPassFilter|CascadedBiQuadFilter"),
    ("plugin glue (copies, clamps, driver)", r"p2000_|^frame|AudioBuffer|ChannelBuffer|\(anonymous namespace\)::frame"),
    ("libc/libm/libstdc++", r"^_|^mem|^str|^f(read|write|open|close|seek|tell)|malloc|free|calloc|log|exp|pow|sqrt|sin|cos|tanh|lround|lrint|std::|operator|__"),
]

def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    top = 0
    if "--top" in sys.argv: top = int(sys.argv[sys.argv.index("--top") + 1]); args.remove(str(top))
    syms = []
    for line in open(args[0]):
        m = re.match(r"([0-9a-f]+) ([0-9a-f]+) [TtWw] (.*)", line)
        if m: syms.append((int(m.group(1), 16) & ~1, int(m.group(2), 16), m.group(3).strip()))
    syms.sort(); starts = [s[0] for s in syms]
    per = {}; total = 0
    for line in open(args[1]):
        vaddr, insns, runs = line.split(); vaddr = int(vaddr, 16) & ~1
        n = int(insns) * int(runs); total += n
        i = bisect.bisect_right(starts, vaddr) - 1
        name = "?"
        if i >= 0 and vaddr < syms[i][0] + max(syms[i][1], 1): name = syms[i][2]
        per[name] = per.get(name, 0) + n
    groups = {g: 0 for g, _ in GROUPS}; groups["other"] = 0
    for name, n in per.items():
        for g, pattern in GROUPS:
            if re.search(pattern, name): groups[g] += n; break
        else: groups["other"] += n
    if "--json" in sys.argv:
        print(json.dumps({"total": total, "groups": groups})); return
    print("total_instructions %d" % total)
    for g, n in groups.items():
        if n: print("  %6.2f %%  %14d  %s" % (100.0 * n / total, n, g))
    if top:
        print("top functions:")
        for name, n in sorted(per.items(), key=lambda kv: -kv[1])[:top]:
            print("  %6.2f %%  %s" % (100.0 * n / total, name[:140]))

if __name__ == "__main__":
    main()
