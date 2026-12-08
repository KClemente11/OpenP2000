/* OpenP2000 auto-tune: analysis and EQ fitting. Runs in the browser (the phone
 * or laptop does the maths; the unit only plays the test signal and applies
 * the result). Pure functions, also loaded by tests/test_tune.mjs under node.
 * Method: pink-noise RTA. Pink noise has equal power per proportional band, so
 * the power in each 1/3-octave band of the recording is the system response
 * (speakers + cabin + microphone) plus a constant. Several listening positions
 * are power-averaged; bands without 10 dB over the noise floor are ignored.
 * The fit places a few peaking filters greedily, cut-biased, limited boost.
 * SPDX-License-Identifier: GPL-2.0
 * Copyright (C) 2026 Yoni Gozman */
(function (root) {
  'use strict';

  function thirdOctaveCenters(fmin, fmax) {
    var out = [];
    for (var i = -20; i <= 13; i++) {
      var f = 1000 * Math.pow(2, i / 3);
      if (f >= (fmin || 20) * 0.97 && f <= (fmax || 20000) * 1.03) out.push(f);
    }
    return out;
  }

  /* in-place radix-2 FFT on re/im (length a power of two) */
  function fft(re, im) {
    var n = re.length, i, j = 0, k, len, t;
    for (i = 1; i < n; i++) {
      var bit = n >> 1;
      for (; j & bit; bit >>= 1) j ^= bit;
      j ^= bit;
      if (i < j) { t = re[i]; re[i] = re[j]; re[j] = t; t = im[i]; im[i] = im[j]; im[j] = t; }
    }
    for (len = 2; len <= n; len <<= 1) {
      var ang = -2 * Math.PI / len, wr = Math.cos(ang), wi = Math.sin(ang);
      for (i = 0; i < n; i += len) {
        var cr = 1, ci = 0;
        for (k = 0; k < len / 2; k++) {
          var a = i + k, b = a + len / 2;
          var xr = re[b] * cr - im[b] * ci, xi = re[b] * ci + im[b] * cr;
          re[b] = re[a] - xr; im[b] = im[a] - xi;
          re[a] += xr; im[a] += xi;
          t = cr * wr - ci * wi; ci = cr * wi + ci * wr; cr = t;
        }
      }
    }
  }

  /* Welch power spectrum (Hann, 50 % overlap): power per FFT bin */
  function welchPSD(x, fftSize) {
    var n = fftSize || 8192, half = n / 2, psd = new Float64Array(half + 1), w = new Float64Array(n), frames = 0;
    for (var i = 0; i < n; i++) w[i] = 0.5 - 0.5 * Math.cos(2 * Math.PI * i / n);
    var re = new Float64Array(n), im = new Float64Array(n);
    for (var s = 0; s + n <= x.length; s += half) {
      for (i = 0; i < n; i++) { re[i] = x[s + i] * w[i]; im[i] = 0; }
      fft(re, im);
      for (i = 0; i <= half; i++) psd[i] += re[i] * re[i] + im[i] * im[i];
      frames++;
    }
    if (frames) for (i = 0; i <= half; i++) psd[i] /= frames;
    return psd;
  }

  /* power in each band (edges at centre * 2^(+-1/6)), in dB */
  function bandLevels(psd, sampleRate, centers) {
    var half = psd.length - 1, binHz = sampleRate / (2 * half);
    return centers.map(function (fc) {
      var lo = fc * Math.pow(2, -1 / 6), hi = fc * Math.pow(2, 1 / 6), p = 0, n = 0;
      for (var b = Math.max(1, Math.ceil(lo / binHz)); b <= Math.min(half, Math.floor(hi / binHz)); b++) { p += psd[b]; n++; }
      if (!n) { var bb = Math.round(fc / binHz); p = bb <= half ? psd[bb] * (hi - lo) / binHz : 0; }
      return 10 * Math.log10(p + 1e-20);
    });
  }

  /* bands from linear power-per-bin data such as AnalyserNode output in dB */
  function bandLevelsFromDb(binDb, sampleRate, centers) {
    var psd = new Float64Array(binDb.length + 1);
    for (var i = 0; i < binDb.length; i++) psd[i] = Math.pow(10, binDb[i] / 10);
    return bandLevels(psd, sampleRate, centers);
  }

  function powerAverage(sets) {
    return sets[0].map(function (_, i) {
      var p = 0;
      sets.forEach(function (s) { p += Math.pow(10, s[i] / 10); });
      return 10 * Math.log10(p / sets.length);
    });
  }

  /* target curves, dB relative; "car": +4 dB bass shelf below ~100 Hz, -1 dB/oct above 1 kHz to -4 dB */
  function target(name, f) {
    if (name === 'car') {
      var bass = 4 / (1 + Math.pow(f / 110, 2));
      var tilt = f > 1000 ? -Math.min(4, Math.log2(f / 1000) * 1.0) : 0;
      return bass + tilt;
    }
    return 0;
  }

  /* RBJ peaking biquad magnitude in dB at frequency f */
  function peakingDb(f, f0, gainDb, q, fs) {
    fs = fs || 48000;
    var A = Math.pow(10, gainDb / 40), w0 = 2 * Math.PI * f0 / fs, alpha = Math.sin(w0) / (2 * q);
    var b0 = 1 + alpha * A, b1 = -2 * Math.cos(w0), b2 = 1 - alpha * A;
    var a0 = 1 + alpha / A, a1 = -2 * Math.cos(w0), a2 = 1 - alpha / A;
    var w = 2 * Math.PI * f / fs, c1 = Math.cos(w), s1 = Math.sin(w), c2 = Math.cos(2 * w), s2 = Math.sin(2 * w);
    var nr = b0 + b1 * c1 + b2 * c2, ni = -(b1 * s1 + b2 * s2);
    var dr = a0 + a1 * c1 + a2 * c2, di = -(a1 * s1 + a2 * s2);
    return 10 * Math.log10((nr * nr + ni * ni) / (dr * dr + di * di));
  }

  function eqResponse(bands, freqs, fs) {
    return freqs.map(function (f) {
      var s = 0;
      bands.forEach(function (b) { if (b.gain_db) s += peakingDb(f, b.freq, b.gain_db, b.q, fs); });
      return s;
    });
  }

  /*
   * fit: measured band levels (dB, any offset) -> parametric bands.
   * opts: {target:'flat'|'car', maxBands, maxBoost, maxCut, fmin, fmax, valid:[bool]}
   * Normalises to the mean of 250 Hz..2 kHz, then places at most maxBands
   * peaking filters at the worst remaining deviation; boosts count half (a dip
   * is often a cancellation that a boost cannot fill, and boost costs headroom).
   */
  function fitEQ(centers, measured, opts) {
    opts = opts || {};
    var maxBands = opts.maxBands || 8, maxBoost = opts.maxBoost == null ? 3 : opts.maxBoost, maxCut = opts.maxCut || 9;
    var fmin = opts.fmin || 60, fmax = opts.fmax || 10000, tname = opts.target || 'flat';
    var valid = opts.valid || centers.map(function () { return true; });
    var ref = 0, nref = 0;
    centers.forEach(function (f, i) { if (f >= 250 && f <= 2000 && valid[i]) { ref += measured[i]; nref++; } });
    ref = nref ? ref / nref : 0;
    var err = centers.map(function (f, i) { return measured[i] - ref - target(tname, f); });
    var use = centers.map(function (f, i) { return valid[i] && f >= fmin && f <= fmax; });
    var bands = [];
    for (var it = 0; it < maxBands; it++) {
      var cur = eqResponse(bands, centers);
      var res = err.map(function (e, i) { return e + cur[i]; });
      var best = -1, score = 0;
      res.forEach(function (r, i) {
        if (!use[i]) return;
        var s = r > 0 ? r : -r * 0.5;	/* r > 0: too loud, cut */
        if (s > score) { score = s; best = i; }
      });
      if (best < 0 || Math.abs(res[best]) < 1.0) break;
      /* width: neighbours with the same sign above half the peak */
      var peak = res[best], lo = best, hi = best;
      while (lo > 0 && use[lo - 1] && res[lo - 1] * peak > 0 && Math.abs(res[lo - 1]) >= Math.abs(peak) / 2) lo--;
      while (hi < centers.length - 1 && use[hi + 1] && res[hi + 1] * peak > 0 && Math.abs(res[hi + 1]) >= Math.abs(peak) / 2) hi++;
      var bw = Math.max(1 / 3, (hi - lo + 1) / 3), p2 = Math.pow(2, bw);
      var q = Math.min(4, Math.max(0.7, Math.sqrt(p2) / (p2 - 1)));
      var fc = Math.sqrt(centers[lo] * centers[hi]);
      var g = -peak;
      if (g > 0) g = Math.min(g, maxBoost);
      else g = Math.max(g, -maxCut);
      /* existing band near the same frequency: merge instead of stacking */
      var merged = false;
      for (var k = 0; k < bands.length; k++) {
        if (Math.abs(Math.log2(bands[k].freq / fc)) < 1 / 6) {
          var ng = bands[k].gain_db + g;
          bands[k].gain_db = Math.max(-maxCut, Math.min(maxBoost, ng));
          merged = true;
          break;
        }
      }
      if (!merged) bands.push({ type: 'peaking', freq: Math.round(fc), gain_db: Math.round(g * 10) / 10, q: Math.round(q * 100) / 100 });
      if (merged && it === maxBands - 1) break;
    }
    /* overlapping boosts may add up: hold the combined boost to maxBoost (+0.5 dB) */
    for (var guard = 0; guard < 40; guard++) {
      var tot = eqResponse(bands, centers), worst = -1, wv = maxBoost + 0.5;
      tot.forEach(function (v, i) { if (use[i] && v > wv) { wv = v; worst = i; } });
      if (worst < 0) break;
      var top = null;
      bands.forEach(function (b) { if (b.gain_db > 0 && (!top || Math.abs(Math.log2(b.freq / centers[worst])) < Math.abs(Math.log2(top.freq / centers[worst])))) top = b; });
      if (!top) break;
      top.gain_db = Math.max(0, top.gain_db - 0.5);
    }
    bands = bands.filter(function (b) { return Math.abs(b.gain_db) >= 0.3; });
    bands.forEach(function (b) { b.gain_db = Math.round(b.gain_db * 10) / 10; });
    bands.sort(function (a, b) { return a.freq - b.freq; });
    var eq = eqResponse(bands, centers);
    var maxGain = Math.max.apply(null, [0].concat(eq));
    var before = rms(err, use), after = rms(err.map(function (e, i) { return e + eq[i]; }), use);
    return { bands: bands, preamp_db: -Math.ceil(maxGain * 10) / 10, deviation_before_db: before, deviation_after_db: after,
             error: err, eq: eq };
  }

  /* fixed-frequency (graphic) backends: one gain per given frequency */
  function fitGraphic(centers, measured, freqs, opts) {
    var p = fitEQ(centers, measured, Object.assign({}, opts, { maxBands: 0 }));
    var maxBoost = (opts && opts.maxBoost != null) ? opts.maxBoost : 3, maxCut = (opts && opts.maxCut) || 9;
    return freqs.map(function (f) {
      var s = 0, n = 0;
      centers.forEach(function (c, i) { if (Math.abs(Math.log2(c / f)) <= 0.5) { s += p.error[i]; n++; } });
      var g = n ? -s / n : 0;
      return { freq: f, gain_db: Math.round(Math.max(-maxCut, Math.min(maxBoost, g)) * 10) / 10 };
    });
  }

  /*
   * openp2000-dsp has exactly 16 peaking bands (MCU: frequency 31..18000 Hz,
   * Q 0.40..24 by index, gain in 2/3 dB steps, no preamp). Put each fitted
   * band (largest first) into the free slot nearest in log frequency; the
   * other slots keep their frequency and Q with 0 dB. Returns the 16 bands to
   * send and the same in fitEQ's form (quantised) for the prediction.
   */
  function packBands(fitted, slots) {
    var used = slots.map(function () { return false; });
    var out = slots.map(function (s) { return { freqHz: s.freqHz, q: s.q, gainDb: 0 }; });
    fitted.slice().sort(function (a, b) { return Math.abs(b.gain_db) - Math.abs(a.gain_db); }).forEach(function (b) {
      var best = -1, d = 1e9;
      slots.forEach(function (s, i) { var x = Math.abs(Math.log2(s.freqHz / b.freq)); if (!used[i] && x < d) { d = x; best = i; } });
      if (best < 0) return;
      used[best] = true;
      out[best] = { freqHz: Math.max(31, Math.min(18000, Math.round(b.freq))), q: Math.max(0.4, Math.min(24, b.q)),
                    gainDb: Math.round(Math.max(-12, Math.min(12, b.gain_db)) * 1.5) / 1.5 };
    });
    out.forEach(function (b) { b.gainDb = Math.round(b.gainDb * 100) / 100; b.q = Math.round(b.q * 1000) / 1000; });
    return { send: out, bands: out.filter(function (b) { return b.gainDb; }).map(function (b) {
      return { type: 'peaking', freq: b.freqHz, gain_db: b.gainDb, q: b.q }; }) };
  }

  function rms(v, use) {
    var s = 0, n = 0;
    v.forEach(function (x, i) { if (use[i]) { s += x * x; n++; } });
    return n ? Math.sqrt(s / n) : 0;
  }

  /* pink noise (Paul Kellet's filter), for tests and the page's demo */
  function pinkNoise(n, seed) {
    var out = new Float64Array(n), b0 = 0, b1 = 0, b2 = 0, b3 = 0, b4 = 0, b5 = 0, b6 = 0, s = seed || 1;
    function rnd() { s ^= s << 13; s >>>= 0; s ^= s >>> 17; s ^= s << 5; s >>>= 0; return s / 2147483648 - 1; }
    for (var i = 0; i < n; i++) {
      var w = rnd();
      b0 = 0.99886 * b0 + w * 0.0555179; b1 = 0.99332 * b1 + w * 0.0750759; b2 = 0.96900 * b2 + w * 0.1538520;
      b3 = 0.86650 * b3 + w * 0.3104856; b4 = 0.55000 * b4 + w * 0.5329522; b5 = -0.7616 * b5 - w * 0.0168980;
      out[i] = (b0 + b1 + b2 + b3 + b4 + b5 + b6 + w * 0.5362) * 0.11; b6 = w * 0.115926;
    }
    return out;
  }

  /* apply a peaking biquad in the time domain (tests: a known "cabin") */
  function filterPeaking(x, f0, gainDb, q, fs) {
    var A = Math.pow(10, gainDb / 40), w0 = 2 * Math.PI * f0 / fs, alpha = Math.sin(w0) / (2 * q);
    var a0 = 1 + alpha / A, b0 = (1 + alpha * A) / a0, b1 = -2 * Math.cos(w0) / a0, b2 = (1 - alpha * A) / a0;
    var a1 = -2 * Math.cos(w0) / a0, a2 = (1 - alpha / A) / a0, y = new Float64Array(x.length), x1 = 0, x2 = 0, y1 = 0, y2 = 0;
    for (var i = 0; i < x.length; i++) {
      var v = b0 * x[i] + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
      x2 = x1; x1 = x[i]; y2 = y1; y1 = v; y[i] = v;
    }
    return y;
  }

  var api = { thirdOctaveCenters: thirdOctaveCenters, fft: fft, welchPSD: welchPSD, bandLevels: bandLevels,
              bandLevelsFromDb: bandLevelsFromDb, powerAverage: powerAverage, target: target, peakingDb: peakingDb,
              eqResponse: eqResponse, fitEQ: fitEQ, fitGraphic: fitGraphic, packBands: packBands, pinkNoise: pinkNoise, filterPeaking: filterPeaking };
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
  else root.Tune = api;
})(this);
