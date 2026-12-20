class_name CombatSounds
extends RefCounted
## Synthesized original combat audio (no samples): player hurt/death,
## per-species hostile attack noises (growl/lunge/bite/hiss/
## screech/rattle/thud), and the werewolf morph/howl. Generated in
## code, MIT like the rest of Argutara; recorded in
## THIRD_PARTY_LICENSES.md as original synth.

static var _cache: Dictionary = {}

static func stream(kind: String) -> AudioStreamWAV:
	if _cache.has(kind):
		return _cache[kind]
	var rate := 22050
	var dur := 0.35
	match kind:
		"player_hurt": dur = 0.28
		"player_death": dur = 1.1
		"growl": dur = 0.55
		"bite": dur = 0.22
		"lunge": dur = 0.4
		"hiss": dur = 0.5
		"screech": dur = 0.45
		"rattle": dur = 0.4
		"groan": dur = 0.6
		"thud": dur = 0.35
		"werewolf_morph": dur = 1.6
		"werewolf_howl": dur = 2.4
	var frames := int(rate * dur)
	var data := PackedByteArray()
	data.resize(frames * 2)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(kind)
	var lp := 0.0
	var phase := 0.0
	for i in frames:
		var t := float(i) / rate
		var p := float(i) / frames
		var env := sin(PI * clampf(p, 0.0, 1.0))
		var sample := 0.0
		match kind:
			"player_hurt":
				# Short grunt: saw-ish voice dropping 190 -> 95 Hz.
				var f := lerpf(190.0, 95.0, p)
				phase += TAU * f / rate
				sample = (sin(phase) * 0.7 + sin(phase * 2.0) * 0.25
					+ rng.randf_range(-0.15, 0.15)) * env
			"player_death":
				var f := lerpf(220.0, 55.0, p * p)
				phase += TAU * f / rate
				sample = (sin(phase) * 0.8 + sin(phase * 1.5) * 0.3) \
					* (1.0 - p) * minf(p * 8.0, 1.0)
			"growl":
				# Low saw with amplitude wobble (throat rumble).
				var f := lerpf(85.0, 60.0, p)
				phase += TAU * f / rate
				var saw := fmod(phase, TAU) / PI - 1.0
				sample = saw * 0.6 * (0.65 + 0.35 * sin(TAU * 22.0 * t)) * env
				sample += rng.randf_range(-0.08, 0.08) * env
			"bite":
				# Jaw clack: two noise bursts.
				var burst := exp(-p * 14.0) + 0.7 * exp(-absf(p - 0.35) * 18.0)
				lp += 0.55 * (rng.randf_range(-1.0, 1.0) - lp)
				sample = lp * burst * 1.4
			"lunge":
				# Whoosh: band noise swelling then cut.
				lp += lerpf(0.05, 0.5, p) * (rng.randf_range(-1.0, 1.0) - lp)
				sample = lp * env * 1.6
			"hiss":
				sample = rng.randf_range(-1.0, 1.0) * 0.4 * env \
					* (0.7 + 0.3 * sin(TAU * 30.0 * t))
			"screech":
				var f := lerpf(1400.0, 700.0, p) + sin(TAU * 40.0 * t) * 120.0
				phase += TAU * f / rate
				sample = sin(phase) * 0.45 * env
			"rattle":
				# Bone clatter: sparse clicks.
				var click := 1.0 if rng.randf() < 0.012 else 0.0
				lp = lp * 0.6 + click * rng.randf_range(-1.0, 1.0)
				sample = lp * env * 1.2
			"groan":
				var f := lerpf(120.0, 80.0, p) + sin(TAU * 6.0 * t) * 8.0
				phase += TAU * f / rate
				sample = (sin(phase) * 0.6 + sin(phase * 2.7) * 0.2) * env
			"thud":
				var f := lerpf(90.0, 45.0, p)
				phase += TAU * f / rate
				sample = sin(phase) * exp(-p * 6.0) * 1.1
			"werewolf_morph":
				# Transformation: strained human grunt sinking into a
				# throat growl, with dry bone-crack clicks as the frame
				# stretches. Timed to the 1.6 s morph animation.
				var f := lerpf(175.0, 62.0, pow(p, 0.75))
				phase += TAU * f / rate
				var saw := fmod(phase, TAU) / PI - 1.0
				var growl_mix := smoothstep(0.18, 0.72, p)
				sample = (sin(phase) * (1.0 - growl_mix) * 0.55
					+ saw * growl_mix * 0.62
					+ sin(phase * 2.03) * 0.18) \
					* (0.72 + 0.28 * sin(TAU * lerpf(9.0, 24.0, p) * t)) \
					* env
				for crack_at in [0.16, 0.31, 0.47, 0.63, 0.79]:
					var age: float = p - float(crack_at)
					if age >= 0.0 and age < 0.045:
						lp += 0.72 * (rng.randf_range(-1.0, 1.0) - lp)
						sample += lp * exp(-age * 95.0) * 0.85
				sample += rng.randf_range(-0.05, 0.05) * env
			"werewolf_howl":
				# Pack Howl: breathy rising call, held with vibrato,
				# falling away. Harmonic voice, no sample.
				var f := 330.0
				if p < 0.30:
					f = lerpf(330.0, 625.0, smoothstep(0.0, 0.30, p))
				elif p < 0.72:
					f = 625.0 + sin(TAU * 5.2 * t) * 13.0
				else:
					f = lerpf(625.0, 470.0,
						smoothstep(0.72, 1.0, p))
				phase += TAU * f / rate
				lp += 0.08 * (rng.randf_range(-1.0, 1.0) - lp)
				var howl_env := smoothstep(0.0, 0.14, p) \
					* (1.0 - smoothstep(0.78, 1.0, p))
				sample = (sin(phase) * 0.72 + sin(phase * 2.0) * 0.24
					+ sin(phase * 3.01) * 0.10 + lp * 0.16) * howl_env
			_:
				sample = sin(TAU * 200.0 * t) * env * 0.4
		var v := clampi(int(sample * 24000.0), -32767, 32767)
		data.encode_s16(i * 2, v)
	var s := AudioStreamWAV.new()
	s.format = AudioStreamWAV.FORMAT_16_BITS
	s.mix_rate = rate
	s.data = data
	_cache[kind] = s
	return s

static func attack_kind(mob_type: String) -> String:
	match mob_type:
		"bear", "wolf", "boar":
			return "growl"
		"spider", "cave_spider":
			return "hiss"
		"skeleton":
			return "rattle"
		"husk":
			return "groan"
		"goblin":
			return "screech"
		"clay_golem", "iron_golem":
			return "thud"
		_:
			return "lunge"

static func selftest() -> bool:
	for kind in ["player_hurt", "player_death", "growl", "bite",
			"lunge", "hiss", "screech", "rattle", "groan", "thud",
			"werewolf_morph", "werewolf_howl"]:
		var s := stream(kind)
		if s == null or s.data.size() < 1000:
			return false
		# Non-silent: some sample must exceed a floor.
		var peak := 0
		for i in range(0, s.data.size(), 200):
			peak = maxi(peak, absi(s.data.decode_s16(i)))
		if peak < 2000:
			return false
	return attack_kind("bear") == "growl" \
		and attack_kind("spider") == "hiss" \
		and attack_kind("skeleton") == "rattle"
