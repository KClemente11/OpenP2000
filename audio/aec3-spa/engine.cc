// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Yoni Gozman
// Call-audio engine of the P2000 SPA echo-cancel plugin. Same pinned WebRTC M131
// sources as the retired audio/aec3 hook (source.json; no longer in the tree). The
// "proven" profiles reproduce what its adapter.cc + the first version of this plugin
// computed, bit for bit
// (checked by smoke-test.sh against the earlier outputs); the fast profiles and
// the p2000.x.* keys change the configuration, see README.md.

#include "engine.h"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <exception>
#include <memory>
#include <new>
#include <optional>
#include <string>
#include <time.h>
#include <vector>

#include "api/audio/echo_canceller3_config.h"
#include "modules/audio_processing/aec3/echo_canceller3.h"
#include "modules/audio_processing/aecm/echo_control_mobile.h"
#include "modules/audio_processing/audio_buffer.h"
#include "modules/audio_processing/gain_controller2.h"
#include "modules/audio_processing/high_pass_filter.h"
#include "modules/audio_processing/ns/noise_suppressor.h"

extern "C" {
#include "settings.h"
}

namespace {
constexpr int kRate = 16000;
constexpr uint32_t kFrame = 160;
constexpr float kUp = 32768.0f, kDown = 1.0f / 32768.0f;

enum class Canceller { kAec3, kAecm, kOff };
enum class Gain { kOff, kAdaptive, kFixed };

struct Options {
	Canceller canceller = Canceller::kAec3;
	bool ns = true;
	Gain gain = Gain::kAdaptive;
	bool hpf = true;
	bool exact16 = true;     // int16 rounding between the stages, as at the stock NS seam
	int echo_preset = P2000_AUDIO_ECHO_DEFAULT;
	int noise_level = P2000_AUDIO_NOISE_HIGH;
	int max_gain_db = 12;
	int fixed_gain_db = 0;
	int delay_ms = -1;
	// AEC3 overrides; -1 keeps the M131 default.
	int refined_blocks = -1, coarse_blocks = -1, ds = -1, num_filters = -1;
	int pre_echo = -1, ext_delay = -1, coarse_output = -1, stationarity = -1;
	int erle_onset = -1, conservative_tail = -1, reverb_nonlinear = -1, hpf_reference = -1;
	// AECM
	int aecm_mode = 3, aecm_cng = 1;
	bool timing = false;
};

struct Lookup {
	p2000_lookup fn;
	void *context;
	const char *get(const char *key) const { return fn ? fn(context, key) : nullptr; }
};

bool parse_bool(const char *s, bool *out) {
	if (!strcmp(s, "true") || !strcmp(s, "1") || !strcmp(s, "on")) { *out = true; return true; }
	if (!strcmp(s, "false") || !strcmp(s, "0") || !strcmp(s, "off")) { *out = false; return true; }
	return false;
}
bool parse_int(const char *s, int lo, int hi, int *out) {
	char *end = nullptr;
	long v = strtol(s, &end, 10);
	if (!end || end == s || *end || v < lo || v > hi) return false;
	*out = (int)v;
	return true;
}

struct Parser {
	Lookup lookup;
	std::string error;
	void fail(const char *key) { if (error.empty()) error = std::string("invalid ") + key; }
	void boolean(const char *key, bool *out) {
		const char *s = lookup.get(key);
		if (s && !parse_bool(s, out)) fail(key);
	}
	void tristate(const char *key, int *out) {
		const char *s = lookup.get(key);
		bool v;
		if (!s) return;
		if (parse_bool(s, &v)) *out = v; else fail(key);
	}
	void integer(const char *key, int lo, int hi, int *out) {
		const char *s = lookup.get(key);
		if (s && !parse_int(s, lo, hi, out)) fail(key);
	}
};

// Profiles. "proven" is the configuration of the call test on the stock firmware
// (M131 defaults, NS High, adaptive AGC2). "fast" and "aecm" are described and
// measured in README.md section 5.
bool apply_profile(const char *name, Options *o) {
	if (!strcmp(name, "proven")) return true;
	if (!strcmp(name, "fast")) {
		o->exact16 = false;
		o->ds = 8;               // delay search on a 2 kHz copy of the signals instead of 4 kHz
		o->pre_echo = 0;         // no second, pre-echo pass over the winning matched filter
		o->num_filters = 3;      // delay search range 0..416 ms instead of 0..608 ms
		o->gain = Gain::kFixed;  // constant gain + limiter: no neural voice detector
		o->fixed_gain_db = 6;
		return true;
	}
	if (!strcmp(name, "aecm")) {
		o->exact16 = false;
		o->canceller = Canceller::kAecm;   // fixed-point mobile canceller, weak in double talk
		o->gain = Gain::kFixed;
		o->fixed_gain_db = 6;
		return true;
	}
	return false;
}

bool parse(const Lookup &lookup, Options *o, std::string *error) {
	Parser p{lookup, {}};
	const char *s;
	if ((s = lookup.get("p2000.profile")) && !apply_profile(s, o)) p.fail("p2000.profile");
	// Stage selection of the first plugin version: none | ns | ns-agc2.
	if ((s = lookup.get("p2000.post"))) {
		if (!strcmp(s, "none")) { o->ns = false; o->gain = Gain::kOff; }
		else if (!strcmp(s, "ns")) { o->ns = true; o->gain = Gain::kOff; }
		else if (!strcmp(s, "ns-agc2")) { o->ns = true; o->gain = Gain::kAdaptive; }
		else p.fail("p2000.post");
	}
	if ((s = lookup.get("p2000.echo_preset"))) {
		if (!strcmp(s, "gentle")) o->echo_preset = P2000_AUDIO_ECHO_GENTLE;
		else if (!strcmp(s, "default")) o->echo_preset = P2000_AUDIO_ECHO_DEFAULT;
		else if (!strcmp(s, "strong")) o->echo_preset = P2000_AUDIO_ECHO_STRONG;
		else p.fail("p2000.echo_preset");
	}
	p.integer("p2000.noise_level", 0, 3, &o->noise_level);
	p.integer("p2000.max_gain_db", 0, 12, &o->max_gain_db);
	p.integer("p2000.fixed_gain_db", 0, 24, &o->fixed_gain_db);
	p.integer("p2000.delay_ms", -1, 500, &o->delay_ms);
	p.boolean("p2000.hpf", &o->hpf);
	bool auto_level = true;
	if ((s = lookup.get("p2000.auto_level"))) {
		if (!parse_bool(s, &auto_level)) p.fail("p2000.auto_level");
		// As in adapter.cc: AGC2 stays as a limiter when automatic level is off.
		if (!auto_level && o->gain == Gain::kAdaptive) { o->gain = Gain::kFixed; o->fixed_gain_db = 0; }
	}
	if (o->gain == Gain::kAdaptive && o->max_gain_db == 0) { o->gain = Gain::kFixed; o->fixed_gain_db = 0; }

	// Expert keys, used by the cost measurements (bench.sh). They override the profile.
	if ((s = lookup.get("p2000.x.aec"))) {
		if (!strcmp(s, "aec3")) o->canceller = Canceller::kAec3;
		else if (!strcmp(s, "aecm")) o->canceller = Canceller::kAecm;
		else if (!strcmp(s, "off")) o->canceller = Canceller::kOff;
		else p.fail("p2000.x.aec");
	}
	p.boolean("p2000.x.ns", &o->ns);
	if ((s = lookup.get("p2000.x.agc"))) {
		if (!strcmp(s, "off")) o->gain = Gain::kOff;
		else if (!strcmp(s, "adaptive")) o->gain = Gain::kAdaptive;
		else if (!strcmp(s, "fixed")) o->gain = Gain::kFixed;
		else p.fail("p2000.x.agc");
	}
	p.boolean("p2000.x.exact16", &o->exact16);
	// M131 cannot build a refined filter shorter than 9 blocks (reverb decay estimator).
	p.integer("p2000.x.refined_blocks", 9, 64, &o->refined_blocks);
	p.integer("p2000.x.coarse_blocks", 1, 64, &o->coarse_blocks);
	p.integer("p2000.x.ds", 4, 8, &o->ds);
	p.integer("p2000.x.num_filters", 1, 10, &o->num_filters);
	p.tristate("p2000.x.pre_echo", &o->pre_echo);
	p.tristate("p2000.x.ext_delay", &o->ext_delay);
	p.tristate("p2000.x.coarse_output", &o->coarse_output);
	p.tristate("p2000.x.stationarity", &o->stationarity);
	p.tristate("p2000.x.erle_onset", &o->erle_onset);
	p.tristate("p2000.x.conservative_tail", &o->conservative_tail);
	p.tristate("p2000.x.reverb_nonlinear", &o->reverb_nonlinear);
	p.tristate("p2000.x.hpf_reference", &o->hpf_reference);
	p.integer("p2000.x.aecm_mode", 0, 4, &o->aecm_mode);
	p.integer("p2000.x.aecm_cng", 0, 1, &o->aecm_cng);
	p.boolean("p2000.x.timing", &o->timing);
	if (o->ds != -1 && o->ds != 4 && o->ds != 8) p.fail("p2000.x.ds");
	if (o->ext_delay == 1 && o->delay_ms < 0) p.fail("p2000.x.ext_delay (needs p2000.delay_ms)");
	*error = p.error;
	return p.error.empty();
}

webrtc::EchoCanceller3Config echo_config(const Options &o) {
	webrtc::EchoCanceller3Config config;
	// Same preset scaling as the retired audio/aec3 adapter.cc (echo_config).
	const float scale = o.echo_preset == P2000_AUDIO_ECHO_GENTLE ? 1.25f :
		o.echo_preset == P2000_AUDIO_ECHO_STRONG ? 0.8f : 1.0f;
	for (auto *tuning : {&config.suppressor.normal_tuning, &config.suppressor.nearend_tuning}) {
		for (auto *mask : {&tuning->mask_lf, &tuning->mask_hf}) {
			mask->enr_transparent *= scale;
			mask->enr_suppress *= scale;
		}
	}
	if (o.refined_blocks > 0) {
		config.filter.refined.length_blocks = o.refined_blocks;
		config.filter.refined_initial.length_blocks =
			std::min<size_t>(config.filter.refined_initial.length_blocks, o.refined_blocks);
	}
	if (o.coarse_blocks > 0) {
		config.filter.coarse.length_blocks = o.coarse_blocks;
		config.filter.coarse_initial.length_blocks =
			std::min<size_t>(config.filter.coarse_initial.length_blocks, o.coarse_blocks);
	}
	if (o.ds > 0) config.delay.down_sampling_factor = o.ds;
	if (o.num_filters > 0) config.delay.num_filters = o.num_filters;
	if (o.pre_echo >= 0) config.delay.detect_pre_echo = o.pre_echo;
	if (o.ext_delay >= 0) config.delay.use_external_delay_estimator = o.ext_delay;
	if (o.coarse_output >= 0) config.filter.enable_coarse_filter_output_usage = o.coarse_output;
	if (o.hpf_reference >= 0) config.filter.high_pass_filter_echo_reference = o.hpf_reference;
	if (o.stationarity >= 0) {
		config.echo_audibility.use_stationarity_properties = o.stationarity;
		config.echo_audibility.use_stationarity_properties_at_init = o.stationarity;
	}
	if (o.erle_onset >= 0) config.erle.onset_detection = o.erle_onset;
	if (o.conservative_tail >= 0)
		config.ep_strength.use_conservative_tail_frequency_response = o.conservative_tail;
	if (o.reverb_nonlinear >= 0) config.echo_model.model_reverb_in_nonlinear_mode = o.reverb_nonlinear;
	return config;
}

webrtc::NsConfig ns_config(const Options &o) {
	webrtc::NsConfig config;
	const webrtc::NsConfig::SuppressionLevel levels[] = {
		webrtc::NsConfig::SuppressionLevel::k6dB, webrtc::NsConfig::SuppressionLevel::k12dB,
		webrtc::NsConfig::SuppressionLevel::k18dB, webrtc::NsConfig::SuppressionLevel::k21dB};
	config.target_level = levels[o.noise_level];
	return config;
}

webrtc::AudioProcessing::Config::GainController2 gain_config(const Options &o) {
	// Adaptive: the settings of the retired audio/aec3 adapter.cc (gain_config).
	webrtc::AudioProcessing::Config::GainController2 config;
	config.enabled = true;
	config.input_volume_controller.enabled = false;
	config.adaptive_digital.enabled = o.gain == Gain::kAdaptive;
	config.adaptive_digital.headroom_db = 5.0f;
	config.adaptive_digital.max_gain_db = static_cast<float>(std::max(1, o.max_gain_db));
	config.adaptive_digital.initial_gain_db = 0.0f;
	config.adaptive_digital.max_gain_change_db_per_second = 3.0f;
	config.adaptive_digital.max_output_noise_level_dbfs = -50.0f;
	// Fixed: constant digital gain followed by the AGC2 limiter; no voice detector is created.
	config.fixed_digital.gain_db = o.gain == Gain::kFixed ? static_cast<float>(o.fixed_gain_db) : 0.0f;
	return config;
}

inline uint64_t thread_ns() {
	struct timespec t;
	clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t);
	return (uint64_t)t.tv_sec * 1000000000ull + (uint64_t)t.tv_nsec;
}
}  // namespace

struct p2000_engine {
	Options options;
	webrtc::AudioBuffer render{kRate, 1, kRate, 1, kRate, 1};
	webrtc::AudioBuffer capture{kRate, 1, kRate, 1, kRate, 1};
	std::unique_ptr<webrtc::EchoCanceller3> aec3;
	void *aecm = nullptr;
	std::unique_ptr<webrtc::HighPassFilter> hpf;
	std::vector<std::vector<float>> hpf_buf;
	std::unique_ptr<webrtc::NoiseSuppressor> ns;
	std::unique_ptr<webrtc::GainController2> gain;
	int16_t far16[kFrame], near16[kFrame], out16[kFrame];
	bool failed = false;
	uint64_t stage_ns[5] = {0, 0, 0, 0, 0};

	~p2000_engine() { if (aecm) webrtc::WebRtcAecm_Free(aecm); }
};

extern "C" p2000_engine *p2000_engine_create(p2000_lookup lookup, void *context,
		char *error, size_t error_size, char *summary, size_t summary_size) {
	auto report = [&](const std::string &text) {
		if (error && error_size) snprintf(error, error_size, "%s", text.c_str());
	};
	try {
		Options o;
		std::string why;
		if (!parse(Lookup{lookup, context}, &o, &why)) { report(why); return nullptr; }
		auto e = std::make_unique<p2000_engine>();
		e->options = o;
		if (o.canceller == Canceller::kAec3) {
			auto config = echo_config(o);
			if (!webrtc::EchoCanceller3Config::Validate(&config)) { report("invalid AEC3 config"); return nullptr; }
			e->aec3 = std::make_unique<webrtc::EchoCanceller3>(config, std::nullopt, kRate, 1, 1);
		} else if (o.canceller == Canceller::kAecm) {
			e->aecm = webrtc::WebRtcAecm_Create();
			webrtc::AecmConfig config;
			config.cngMode = (int16_t)o.aecm_cng;
			config.echoMode = (int16_t)o.aecm_mode;
			if (!e->aecm || webrtc::WebRtcAecm_Init(e->aecm, kRate) ||
			    webrtc::WebRtcAecm_set_config(e->aecm, config)) { report("AECM init failed"); return nullptr; }
		}
		if (o.hpf) {
			e->hpf = std::make_unique<webrtc::HighPassFilter>(kRate, 1);
			e->hpf_buf.assign(1, std::vector<float>(kFrame, 0.0f));
		}
		if (o.ns) e->ns = std::make_unique<webrtc::NoiseSuppressor>(ns_config(o), kRate, 1);
		if (o.gain != Gain::kOff) {
			const auto config = gain_config(o);
			if (!webrtc::GainController2::Validate(config)) { report("invalid AGC2 config"); return nullptr; }
			e->gain = std::make_unique<webrtc::GainController2>(
				config, webrtc::InputVolumeController::Config(), kRate, 1, true);
		}
		if (summary && summary_size)
			snprintf(summary, summary_size,
				"canceller=%s ns=%d(level %d) gain=%s(max %d dB, fixed %d dB) hpf=%d exact16=%d delay=%d "
				"refined=%d coarse=%d ds=%d filters=%d pre_echo=%d ext_delay=%d",
				o.canceller == Canceller::kAec3 ? "aec3" : o.canceller == Canceller::kAecm ? "aecm" : "off",
				o.ns, o.noise_level,
				o.gain == Gain::kAdaptive ? "adaptive" : o.gain == Gain::kFixed ? "fixed" : "off",
				o.max_gain_db, o.fixed_gain_db, o.hpf, o.exact16, o.delay_ms,
				o.refined_blocks, o.coarse_blocks, o.ds, o.num_filters, o.pre_echo, o.ext_delay);
		return e.release();
	} catch (const std::exception &e) {
		report(std::string("engine creation failed: ") + e.what());
		return nullptr;
	} catch (...) {
		report("engine creation failed");
		return nullptr;
	}
}

extern "C" void p2000_engine_destroy(p2000_engine *engine) {
	try { delete engine; } catch (...) { }
}

extern "C" int p2000_engine_failed(const p2000_engine *engine) { return engine && engine->failed; }
extern "C" const uint64_t *p2000_engine_stage_ns(const p2000_engine *engine) { return engine->stage_ns; }

namespace {
// Returns false after a DSP failure. `out` receives FloatS16 samples.
bool frame(p2000_engine &e, const float *mic, const float *ref, float *out) {
	const Options &o = e.options;
	const bool timing = o.timing;
	uint64_t t0 = timing ? thread_ns() : 0, t1;
#define STAGE(index) do { if (timing) { t1 = thread_ns(); e.stage_ns[index] += t1 - t0; t0 = t1; } } while (0)

	// Reference first: AEC3 needs render before the matching capture frame.
	if (e.aec3) {
		float *r = e.render.channels()[0];
		for (uint32_t i = 0; i < kFrame; ++i) {
			const float v = std::clamp(ref[i], -1.0f, 1.0f) * kUp;
			if (!(v == v)) return false;
			r[i] = std::min(v, 32767.0f);
		}
		e.aec3->AnalyzeRender(&e.render);
	} else if (e.aecm) {
		for (uint32_t i = 0; i < kFrame; ++i)
			e.far16[i] = (int16_t)std::lrintf(std::clamp(ref[i] * kUp, -32768.0f, 32767.0f));
		if (webrtc::WebRtcAecm_BufferFarend(e.aecm, e.far16, kFrame)) return false;
	}
	STAGE(0);

	float *c = e.capture.channels()[0];
	if (e.hpf) {
		float *h = e.hpf_buf[0].data();
		for (uint32_t i = 0; i < kFrame; ++i) h[i] = std::clamp(mic[i], -1.0f, 1.0f) * kUp;
		e.hpf->Process(&e.hpf_buf);
		for (uint32_t i = 0; i < kFrame; ++i) {
			if (!std::isfinite(h[i])) return false;
			c[i] = std::clamp(h[i], -32768.0f, 32767.0f);
		}
	} else {
		for (uint32_t i = 0; i < kFrame; ++i) {
			const float v = std::clamp(mic[i], -1.0f, 1.0f) * kUp;
			if (!(v == v)) return false;
			c[i] = std::min(v, 32767.0f);
		}
	}
	STAGE(1);

	if (e.aec3) {
		if (o.delay_ms >= 0) e.aec3->SetAudioBufferDelay(o.delay_ms);
		e.aec3->AnalyzeCapture(&e.capture);
		e.aec3->ProcessCapture(&e.capture, false);
		c = e.capture.channels()[0];
		for (uint32_t i = 0; i < kFrame; ++i) {
			if (!std::isfinite(c[i])) return false;
			c[i] = std::clamp(c[i], -32768.0f, 32767.0f);
		}
	} else if (e.aecm) {
		for (uint32_t i = 0; i < kFrame; ++i) e.near16[i] = (int16_t)std::lrintf(c[i]);
		if (webrtc::WebRtcAecm_Process(e.aecm, e.near16, nullptr, e.out16, kFrame,
				(int16_t)std::max(0, o.delay_ms))) return false;
		for (uint32_t i = 0; i < kFrame; ++i) c[i] = (float)e.out16[i];
	}
	STAGE(2);

	const bool post = e.ns || e.gain;
	if (post && o.exact16)
		for (uint32_t i = 0; i < kFrame; ++i) c[i] = (float)(int16_t)std::lrintf(c[i]);
	if (e.ns) {
		e.ns->Analyze(e.capture);
		e.ns->Process(&e.capture);
		c = e.capture.channels()[0];
	}
	STAGE(3);
	if (e.gain) {
		e.gain->Process(std::nullopt, false, &e.capture);
		c = e.capture.channels()[0];
	}
	if (post) {
		for (uint32_t i = 0; i < kFrame; ++i) {
			if (!std::isfinite(c[i])) return false;
			const float v = std::clamp(c[i], -32768.0f, 32767.0f);
			c[i] = o.exact16 ? (float)(int16_t)std::lround(v) : v;
		}
	}
	STAGE(4);
#undef STAGE
	for (uint32_t i = 0; i < kFrame; ++i) out[i] = c[i] * kDown;
	return true;
}
}  // namespace

extern "C" int p2000_engine_process(p2000_engine *engine, const float *microphone,
		const float *reference, float *out, uint32_t samples) {
	if (!engine || !microphone || !reference || !out || samples % kFrame) return -1;
	for (uint32_t off = 0; off < samples; off += kFrame) {
		bool ok = false;
		if (!engine->failed) {
			try { ok = frame(*engine, microphone + off, reference + off, out + off); }
			catch (...) { ok = false; }
			if (!ok) engine->failed = true;
		}
		if (!ok && out + off != microphone + off)
			std::memcpy(out + off, microphone + off, kFrame * sizeof(float));
	}
	return 0;
}
