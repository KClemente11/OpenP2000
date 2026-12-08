// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Yoni Gozman
// SPA echo-cancel plugin around the P2000 call-audio engine (engine.cc): WebRTC
// M131 AEC3 (or the mobile canceller AECM), noise suppression, AGC2 and the
// WebRTC high-pass filter, mono 16 kHz, 160-sample (10 ms) frames, no internal
// resampling. The default profile is the configuration proven on the stock
// firmware; p2000.profile selects the cheaper ones (README.md section 5).
//
// Loaded by libpipewire-module-echo-cancel as library.name = aec/libspa-aec-p2000
// (interface spa_audio_aec, PipeWire 1.4.2, modelled on spa/plugins/aec/aec-webrtc.cpp).
// The module must run with audio.rate = 16000 and one channel; PipeWire's own
// stream adapters do the 48 kHz <-> 16 kHz conversion at the edges.
//
// All engine state is allocated in init2(); run() allocates nothing and never blocks.

#include <cerrno>
#include <cstring>
#include <initializer_list>
#include <new>

#include <spa/interfaces/audio/aec.h>
#include <spa/support/log.h>
#include <spa/support/plugin.h>
#include <spa/utils/names.h>
#include <spa/utils/string.h>

#include "engine.h"

namespace {
constexpr uint32_t kRate = 16000;
constexpr uint32_t kFrame = 160;

struct impl_data {
	struct spa_handle handle;
	struct spa_audio_aec aec;
	struct spa_log *log;
	p2000_engine *engine = nullptr;
};

const char *lookup(void *context, const char *key) {
	auto args = static_cast<const struct spa_dict *>(context);
	return args ? spa_dict_lookup(args, key) : nullptr;
}

void destroy_state(impl_data *impl) {
	if (impl->engine) p2000_engine_destroy(impl->engine);
	impl->engine = nullptr;
}

// Order of the rec/out/play arguments matches how module-echo-cancel.c calls init2().
int p2000_init2(void *object, const struct spa_dict *args,
		struct spa_audio_info_raw *rec_info, struct spa_audio_info_raw *out_info,
		struct spa_audio_info_raw *play_info) {
	auto impl = static_cast<impl_data *>(object);
	if (rec_info->rate != kRate || out_info->rate != kRate || play_info->rate != kRate) {
		spa_log_error(impl->log, "aec-p2000 needs audio.rate = 16000 (got %u)", rec_info->rate);
		return -EINVAL;
	}
	// Mono everywhere; the module adopts the channel counts we return.
	for (auto *info : {rec_info, out_info, play_info}) {
		info->channels = 1;
		info->position[0] = SPA_AUDIO_CHANNEL_MONO;
	}
	destroy_state(impl);
	char error[160] = "", summary[400] = "";
	impl->engine = p2000_engine_create(lookup, const_cast<struct spa_dict *>(args),
			error, sizeof(error), summary, sizeof(summary));
	if (!impl->engine) {
		spa_log_error(impl->log, "aec-p2000: %s", error);
		return -EINVAL;
	}
	spa_log_info(impl->log, "aec-p2000: %s", summary);
	return 0;
}

int p2000_init(void *object, const struct spa_dict *args, const struct spa_audio_info_raw *info) {
	struct spa_audio_info_raw rec = *info, out = *info, play = *info;
	int res = p2000_init2(object, args, &rec, &out, &play);
	if (res == 0 && (rec.channels != info->channels || play.channels != info->channels))
		res = -EINVAL;   // legacy init() cannot change the channel count
	return res;
}

int p2000_run(void *object, const float *rec[], const float *play[], float *out[], uint32_t n) {
	auto impl = static_cast<impl_data *>(object);
	if (!impl->engine || n % kFrame != 0) return -EINVAL;
	// After a DSP error the engine passes the microphone through (no logging or
	// reset in the realtime thread).
	return p2000_engine_process(impl->engine, rec[0], play[0], out[0], n) ? -EINVAL : 0;
}

const struct spa_audio_aec_methods impl_aec = {
	SPA_VERSION_AUDIO_AEC_METHODS,
	nullptr,       // add_listener
	p2000_init,
	p2000_run,
	nullptr,       // set_props
	nullptr,       // activate   (-ENOTSUP is accepted by the module)
	nullptr,       // deactivate
	nullptr, nullptr, nullptr,   // enum_props, get_params, set_params
	p2000_init2,
};

int impl_get_interface(struct spa_handle *handle, const char *type, void **interface) {
	if (!handle || !interface) return -EINVAL;
	auto impl = reinterpret_cast<impl_data *>(handle);
	if (spa_streq(type, SPA_TYPE_INTERFACE_AUDIO_AEC)) *interface = &impl->aec;
	else return -ENOENT;
	return 0;
}

int impl_clear(struct spa_handle *handle) {
	if (!handle) return -EINVAL;
	auto impl = reinterpret_cast<impl_data *>(handle);
	destroy_state(impl);
	impl->~impl_data();
	return 0;
}

size_t impl_get_size(const struct spa_handle_factory *, const struct spa_dict *) {
	return sizeof(impl_data);
}

int impl_init(const struct spa_handle_factory *factory, struct spa_handle *handle,
		const struct spa_dict *, const struct spa_support *support, uint32_t n_support) {
	if (!factory || !handle) return -EINVAL;
	auto impl = new (handle) impl_data();
	impl->handle.version = SPA_VERSION_HANDLE;
	impl->handle.get_interface = impl_get_interface;
	impl->handle.clear = impl_clear;
	impl->aec.iface = SPA_INTERFACE_INIT(SPA_TYPE_INTERFACE_AUDIO_AEC, SPA_VERSION_AUDIO_AEC,
			&impl_aec, impl);
	impl->aec.name = "p2000-aec3";
	impl->aec.info = nullptr;
	impl->aec.latency = "160/16000";   // one 10 ms frame; the module scales it to node.latency
	impl->log = static_cast<struct spa_log *>(spa_support_find(support, n_support, SPA_TYPE_INTERFACE_Log));
	return 0;
}

const struct spa_interface_info impl_interfaces[] = {{SPA_TYPE_INTERFACE_AUDIO_AEC}};

int impl_enum_interface_info(const struct spa_handle_factory *factory,
		const struct spa_interface_info **info, uint32_t *index) {
	if (!factory || !info || !index) return -EINVAL;
	if (*index != 0) return 0;
	*info = &impl_interfaces[(*index)++];
	return 1;
}

const struct spa_handle_factory factory = {
	SPA_VERSION_HANDLE_FACTORY,
	SPA_NAME_AEC,
	nullptr,
	impl_get_size,
	impl_init,
	impl_enum_interface_info,
};
}  // namespace

extern "C" SPA_EXPORT int spa_handle_factory_enum(const struct spa_handle_factory **out, uint32_t *index) {
	if (!out || !index) return -EINVAL;
	if (*index != 0) return 0;
	*out = &factory;
	++*index;
	return 1;
}
