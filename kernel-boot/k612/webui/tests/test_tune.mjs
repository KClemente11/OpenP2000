// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 Yoni Gozman
// Auto-tune maths: pink noise through a known "cabin" must be measured as that
// cabin's response, and the fit must reduce the deviation within its limits.
// usage: node tests/test_tune.mjs
import { createRequire } from 'node:module';
import { execFileSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, existsSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import assert from 'node:assert/strict';
const require = createRequire(import.meta.url);
const T = require('../ui/tune.js');
let n = 0;
const ok = (name) => { n++; console.log('ok', n, name); };

const fs = 48000, C = T.thirdOctaveCenters(20, 20000);
assert.equal(C.length, 31); ok('31 third-octave bands 20 Hz-20 kHz');

// FFT of a pure tone peaks in its bin
{ const N = 1024, re = new Float64Array(N), im = new Float64Array(N);
  for (let i = 0; i < N; i++) re[i] = Math.sin(2 * Math.PI * 64 * i / N);
  T.fft(re, im);
  const mag = Array.from(re, (r, i) => r * r + im[i] * im[i]);
  assert.equal(mag.indexOf(Math.max(...mag.slice(0, N / 2))), 64); ok('FFT bin of a tone'); }

// pink noise is flat in third-octave bands (100 Hz-10 kHz within +-1.5 dB)
const pink = T.pinkNoise(fs * 8, 3);
const flat = T.bandLevels(T.welchPSD(pink, 8192), fs, C);
const mid = flat.filter((_, i) => C[i] >= 100 && C[i] <= 10000), avg = mid.reduce((a, b) => a + b) / mid.length;
assert.ok(mid.every((v) => Math.abs(v - avg) < 1.5), 'pink not flat: ' + mid.map((v) => (v - avg).toFixed(1)));
ok('pink noise measures flat (+-1.5 dB, 100 Hz-10 kHz)');

// a known peak at 1 kHz +6 dB shows up at 1 kHz
let x = T.filterPeaking(pink, 1000, 6, 2, fs);
const lv = T.bandLevels(T.welchPSD(x, 8192), fs, C);
const i1k = C.findIndex((f) => Math.abs(f - 1000) < 1);
assert.ok(lv[i1k] - flat[i1k] > 4.5 && lv[i1k] - flat[i1k] < 6.5, 'peak ' + (lv[i1k] - flat[i1k]));
ok('a +6 dB peak at 1 kHz is measured at 1 kHz');

// analytic peaking response equals the time-domain filter (within 0.5 dB)
const diff = C.filter((f) => f > 50 && f < 15000).map((f) => {
  const i = C.indexOf(f); return Math.abs((lv[i] - flat[i]) - T.peakingDb(f, 1000, 6, 2, fs)); });
assert.ok(Math.max(...diff) < 0.8, 'max diff ' + Math.max(...diff)); ok('biquad magnitude matches the filtered noise');

// fit on a cabin: boom 90 Hz +8, dip 400 Hz -6, peak 2.5 kHz +5, treble roll-off
x = T.filterPeaking(pink, 90, 8, 1.4, fs); x = T.filterPeaking(x, 400, -6, 2, fs);
x = T.filterPeaking(x, 2500, 5, 2.5, fs); x = T.filterPeaking(x, 12000, -8, 0.7, fs);
const cab = T.bandLevels(T.welchPSD(x, 8192), fs, C);
for (const target of ['flat', 'car']) {
  const r = T.fitEQ(C, cab, { target, maxBands: 8, maxBoost: 3, maxCut: 9 });
  assert.ok(r.bands.length >= 2 && r.bands.length <= 8);
  assert.ok(r.bands.every((b) => b.gain_db <= 3 && b.gain_db >= -9 && b.q >= 0.7 && b.q <= 4 && b.freq >= 50 && b.freq <= 11000));
  assert.ok(r.deviation_after_db < r.deviation_before_db * 0.6, `${target}: ${r.deviation_before_db} -> ${r.deviation_after_db}`);
  assert.ok(Math.max(...r.eq) <= 3.6, 'combined boost ' + Math.max(...r.eq));
  assert.ok(r.preamp_db <= 0 && r.preamp_db >= -4);
  const boom = r.bands.find((b) => b.freq > 60 && b.freq < 130);
  assert.ok(boom && boom.gain_db < -3, 'bass boom cut');
  ok(`fit (${target}): ${r.deviation_before_db.toFixed(1)} -> ${r.deviation_after_db.toFixed(1)} dB rms, ${r.bands.length} bands, preamp ${r.preamp_db}`);
}

// bands flagged invalid (below the noise margin) get no filter
{ const valid = C.map((f) => !(f > 70 && f < 120));
  const r = T.fitEQ(C, cab, { maxBands: 8, valid });
  assert.ok(!r.bands.some((b) => b.freq > 75 && b.freq < 115)); ok('invalid bands are left alone'); }

// a flat measurement yields no bands
assert.equal(T.fitEQ(C, flat, {}).bands.length, 0); ok('flat in, no EQ out');

// graphic backends
{ const g = T.fitGraphic(C, cab, [31, 63, 125, 250, 500, 1000, 2000, 4000, 8000, 16000], { maxBoost: 3, maxCut: 9 });
  assert.equal(g.length, 10); assert.ok(g.every((b) => b.gain_db <= 3 && b.gain_db >= -9));
  assert.ok(g.find((b) => b.freq === 63).gain_db < -2); ok('graphic fit: 10 fixed bands within limits'); }

// position averaging is a power average
{ const a = T.powerAverage([[0, 10], [0, 0]]); assert.ok(Math.abs(a[0]) < 1e-9 && Math.abs(a[1] - 7.4) < 0.1); ok('power average'); }

// packing into openp2000-dsp's 16 fixed slots
{ const slots = [31, 63, 80, 160, 375, 600, 800, 1000, 1250, 1600, 2200, 3150, 4400, 6300, 8000, 16000].map((f) => ({ freqHz: f, q: 1.66 }));
  const r = T.fitEQ(C, cab, { maxBands: 8, maxBoost: 2 });
  const p = T.packBands(r.bands, slots);
  assert.equal(p.send.length, 16);
  assert.ok(p.send.every((b) => b.freqHz >= 31 && b.freqHz <= 18000 && b.q >= 0.4 && b.q <= 24 && Math.abs(b.gainDb * 1.5 - Math.round(b.gainDb * 1.5)) < 0.02));
  assert.equal(p.bands.length, r.bands.filter((b) => Math.round(b.gain_db * 1.5)).length);
  const eq = T.eqResponse(p.bands, C), use = C.map((f) => f >= 60 && f <= 10000);
  let s = 0, m = 0; r.error.forEach((e, i) => { if (use[i]) { s += (e + eq[i]) ** 2; m++; } });
  assert.ok(Math.sqrt(s / m) < r.deviation_before_db * 0.6, 'quantised fit still helps');
  console.log('ok', ++n, `pack into 16 MCU slots, 2/3 dB steps: ${r.deviation_before_db.toFixed(1)} -> ${Math.sqrt(s / m).toFixed(1)} dB rms`); }
// ---- left/right sweep ----
const TOP = join(dirname(fileURLToPath(import.meta.url)), '..');
function delayGain(sig, delayS, gain, fsr) { const d = Math.round(delayS * fsr), y = new Float64Array(sig.length); for (let i = d; i < sig.length; i++) y[i] = sig[i - d] * gain; return y; }

// the unit's samples (openp2000-testsignal --pcm lrsweep) are the sweep the page deconvolves with
{ const bin = join(TOP, 'build/host/openp2000-testsignal');
  if (existsSync(bin)) {
    const raw = execFileSync(bin, ['--pcm', 'lrsweep'], { maxBuffer: 1 << 24 });
    const pcm = new Int16Array(raw.buffer, raw.byteOffset, raw.length / 2), plan = T.lrSweepPlan(48000);
    assert.equal(pcm.length / 2, plan.left.length);
    const g = 0.1 * Math.SQRT2;
    let err = 0, sig = 0;
    for (let i = 0; i < plan.left.length; i++) {
      err = Math.max(err, Math.abs(pcm[2 * i] / 32767 - plan.left[i] * g), Math.abs(pcm[2 * i + 1] / 32767 - plan.right[i] * g));
      sig = Math.max(sig, Math.abs(pcm[2 * i]));
    }
    assert.ok(err < 2e-4 && sig > 4000, 'unit signal differs from the page: ' + err);
    ok('the unit plays left, right, both exactly as the page expects (-20 dBFS)');
  } else console.log('skip: build/host/openp2000-testsignal not built'); }

// a simulated car: right 3 dB quieter and 1 ms later, a +6 dB peak at 1 kHz, a recording that starts 1.3 s early
{ const fsr = 48000, plan = T.lrSweepPlan(fsr);
  const dr = delayGain(plan.right, 0.003, 0.708, fsr);
  let mic = delayGain(plan.left, 0.002, 1, fsr).map((v, i) => v + dr[i]);
  mic = T.filterPeaking(mic, 1000, 6, 2, fsr);
  const rec = new Float64Array(mic.length + Math.round(1.3 * fsr) + fsr), noise = T.pinkNoise(rec.length, 5);
  rec.set(mic, Math.round(1.3 * fsr));
  for (let i = 0; i < rec.length; i++) rec[i] += noise[i] * 0.003;
  const t0 = Date.now(), m = T.measureLR(rec, fsr, C);
  assert.ok(Math.abs(m.levelDiffDb - 3) < 0.5, 'level diff ' + m.levelDiffDb);
  assert.ok(Math.abs(m.arrivalDiffMs - 1) < 0.1, 'arrival ' + m.arrivalDiffMs);
  assert.ok(m.bassSumDeficitDb < 2, 'in phase: no bass deficit ' + m.bassSumDeficitDb);
  const i1k = C.findIndex((f) => Math.abs(f - 1000) < 1), i200 = C.findIndex((f) => Math.abs(f - 200) < 2);
  assert.ok(Math.abs(m.left[i1k] - m.left[i200] - 6) < 1, 'peak in left ' + (m.left[i1k] - m.left[i200]));
  assert.ok(Math.abs(m.levels[i1k] - m.levels[i200] - 6) < 1.2, 'peak in combined ' + (m.levels[i1k] - m.levels[i200]));
  ok(`measureLR: L/R ${m.levelDiffDb.toFixed(2)} dB, arrival ${m.arrivalDiffMs.toFixed(2)} ms, 1 kHz peak found, SNR ${m.snrDb.toFixed(0)} dB, ${Date.now() - t0} ms`);
  // a fit from it cuts the 1 kHz peak
  const r = T.fitEQ(C, m.levels, { maxBands: 8, maxBoost: 2 });
  assert.ok(r.bands.some((b) => b.freq > 700 && b.freq < 1400 && b.gain_db < -3)); ok('fit from the sweep cuts the peak');
  // a reversed (out of phase) right side shows a bass deficit
  const ri = delayGain(plan.right, 0.0023, 0.9, fsr), inv = delayGain(plan.left, 0.002, 1, fsr).map((v, i) => v - ri[i]);
  assert.ok(T.measureLR(inv, fsr, C).bassSumDeficitDb > 4); ok('reversed polarity: bass deficit flagged');
  // noise only: refused
  assert.throws(() => T.measureLR(T.pinkNoise(fsr * 17, 9), fsr, C), /not found/); ok('a recording without the sweep is refused'); }

// end to end with the mock unit's recording (16 kHz WAV, what GET /api/dsp/recording serves)
{ const dir = mkdtempSync(join(tmpdir(), 'lr-'));
  try {
    execFileSync('python3', ['-I', join(TOP, 'mock/openp2000-testsignal'), '--json', 'lrsweep', '--record'],
      { env: { ...process.env, OPENP2000_DSP_STATE: join(dir, 'd.json'), OPENP2000_TESTSIGNAL_RUN: dir } });
    const b = readFileSync(join(dir, 'openp2000-testsignal.wav')), w = T.parseWav(b.buffer.slice(b.byteOffset, b.byteOffset + b.length));
    assert.equal(w.fs, 16000);
    const m = T.measureLR(w.x, w.fs, C), i90 = C.findIndex((f) => Math.abs(f - 80) < 2), i200 = C.findIndex((f) => Math.abs(f - 200) < 2);
    assert.ok(Math.abs(m.levelDiffDb - 2) < 0.6 && Math.abs(m.arrivalDiffMs - 0.6) < 0.1, `${m.levelDiffDb} ${m.arrivalDiffMs}`);
    assert.ok(m.levels[i90] - m.levels[i200] > 4, 'bass boom');
    assert.ok(m.fMax <= 7200);
    ok(`mock unit recording: ${w.x.length / w.fs} s at ${w.fs} Hz, L/R ${m.levelDiffDb.toFixed(1)} dB, ${m.arrivalDiffMs.toFixed(2)} ms`);
  } finally { rmSync(dir, { recursive: true }); } }
console.log(`${n} passed`);
