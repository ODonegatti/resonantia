"""Gerador sintético determinístico multi-timbre com ground-truth exato em ms.

Gera faixas musicais procedurais em CPU a partir de uma seed fixa cobrindo:
  - 5 famílias de timbres: kick, snare, hi-hat (closed/open), bass e acordes/arpejos;
  - BPMs variados (70–175 BPM) e compassos 3/4 e 4/4;
  - Variações dinâmicas estruturadas (calm, groove, buildup, drop, cooldown);
  - Ground-truth sub-milissegundo exato (beats_ms, downbeats_ms, onsets_ms) sem deriva
    de fase ou atraso de grupo de filtros IIR.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import math
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Literal

import numpy as np
import soundfile as sf
import torch
from scipy import signal

from resonantia_ml.data.audio_features import (
    DEFAULT_MAX_PEAK,
    DEFAULT_SAMPLE_RATE,
    DEFAULT_TARGET_RMS,
    normalize_waveform,
)

TimeSignature = Literal["3/4", "4/4"]
SectionName = Literal["calm", "groove", "buildup", "drop", "cooldown"]

MIN_BPM: float = 70.0
MAX_BPM: float = 175.0
SUPPORTED_TIME_SIGNATURES: tuple[TimeSignature, ...] = ("3/4", "4/4")
DEFAULT_MIN_ONSET_SEPARATION_MS: float = 15.0
MIN_AUDIBLE_EVENT_GAIN: float = 0.03

_SCALES: dict[str, tuple[int, ...]] = {
    "natural_minor": (0, 2, 3, 5, 7, 8, 10),
    "harmonic_minor": (0, 2, 3, 5, 7, 8, 11),
    "dorian": (0, 2, 3, 5, 7, 9, 10),
    "phrygian": (0, 1, 3, 5, 7, 8, 10),
    "major": (0, 2, 4, 5, 7, 9, 11),
}

_PROGRESSIONS: tuple[tuple[int, int, int, int], ...] = (
    (0, 5, 3, 4),
    (0, 3, 6, 4),
    (0, 5, 2, 6),
    (0, 4, 5, 3),
    (0, 2, 5, 4),
)

_STYLE_PRESETS_4_4: tuple[str, ...] = (
    "four_on_the_floor",
    "syncopated_groove",
    "gothic_halftime",
    "driving_breakbeat",
)

_STYLE_PRESETS_3_4: tuple[str, ...] = (
    "gothic_waltz",
    "triple_march",
    "arpeggiated_triple",
)


@dataclass(frozen=True, slots=True)
class SectionSpec:
    """Bloco estrutural de dinâmica e orquestração ao longo dos compassos."""

    name: SectionName
    start_bar: int
    num_bars: int
    energy_scale: float
    use_kick: bool
    use_snare: bool
    use_hihat: bool
    use_bass: bool
    use_chords: bool
    use_arp: bool
    crescendo: bool = False

    def to_dict(self) -> dict[str, Any]:
        """Serializa metadados da seção dinâmica para JSON."""
        return {
            "name": self.name,
            "start_bar": self.start_bar,
            "num_bars": self.num_bars,
            "energy_scale": round(self.energy_scale, 4),
            "use_kick": self.use_kick,
            "use_snare": self.use_snare,
            "use_hihat": self.use_hihat,
            "use_bass": self.use_bass,
            "use_chords": self.use_chords,
            "use_arp": self.use_arp,
            "crescendo": self.crescendo,
        }


@dataclass(frozen=True, slots=True)
class SyntheticTrackConfig:
    """Configuração imutável e validada para síntese determinística de uma faixa."""

    seed: int = 42
    duration_sec: float = 16.0
    sample_rate: int = DEFAULT_SAMPLE_RATE
    bpm: float | None = None
    time_signature: TimeSignature | None = None
    lead_in_sec: float | None = None
    swing_ratio: float | None = None
    enable_dynamic_sections: bool = True
    add_ambient_noise: bool = True
    noise_floor_db: float | None = None
    min_onset_separation_ms: float = DEFAULT_MIN_ONSET_SEPARATION_MS
    normalize: bool = True
    target_rms: float = DEFAULT_TARGET_RMS
    max_peak: float = DEFAULT_MAX_PEAK
    track_id: str | None = None

    def __post_init__(self) -> None:
        if self.seed < 0:
            raise ValueError(f"seed deve ser >= 0; recebido: {self.seed}")
        if not (2.0 <= self.duration_sec <= 300.0):
            raise ValueError(
                f"duration_sec deve estar em [2.0, 300.0]; recebido: {self.duration_sec}"
            )
        if self.sample_rate < 8_000:
            raise ValueError(f"sample_rate deve ser >= 8000 Hz; recebido: {self.sample_rate}")
        if self.bpm is not None and not (MIN_BPM <= self.bpm <= MAX_BPM):
            raise ValueError(
                f"bpm deve estar em [{MIN_BPM}, {MAX_BPM}]; recebido: {self.bpm}"
            )
        if self.time_signature is not None and self.time_signature not in SUPPORTED_TIME_SIGNATURES:
            raise ValueError(
                f"time_signature deve ser um de {SUPPORTED_TIME_SIGNATURES}; recebido: {self.time_signature!r}"
            )
        if self.lead_in_sec is not None and not (0.0 <= self.lead_in_sec <= self.duration_sec - 1.0):
            raise ValueError(
                f"lead_in_sec deve estar em [0.0, duration_sec - 1.0]; recebido: {self.lead_in_sec}"
            )
        if self.swing_ratio is not None and not (0.0 <= self.swing_ratio <= 0.25):
            raise ValueError(
                f"swing_ratio deve estar em [0.0, 0.25]; recebido: {self.swing_ratio}"
            )
        if self.noise_floor_db is not None and not (-90.0 <= self.noise_floor_db <= -20.0):
            raise ValueError(
                f"noise_floor_db deve estar em [-90.0, -20.0] dB; recebido: {self.noise_floor_db}"
            )
        if self.min_onset_separation_ms < 0.0:
            raise ValueError(
                f"min_onset_separation_ms deve ser >= 0.0; recebido: {self.min_onset_separation_ms}"
            )
        if self.target_rms <= 0.0:
            raise ValueError(f"target_rms deve ser > 0.0; recebido: {self.target_rms}")
        if not (0.0 < self.max_peak <= 1.0):
            raise ValueError(f"max_peak deve estar em (0.0, 1.0]; recebido: {self.max_peak}")
        if self.track_id is not None and not self.track_id.strip():
            raise ValueError("track_id não pode ser string vazia.")


@dataclass(frozen=True, slots=True)
class SyntheticGroundTruth:
    """Rótulos temporais exatos em milissegundos derivados dos índices de amostra."""

    beats_ms: tuple[float, ...]
    downbeats_ms: tuple[float, ...]
    onsets_ms: tuple[float, ...]

    @property
    def beats_sec(self) -> tuple[float, ...]:
        """Converte beats_ms para segundos."""
        return tuple(round(t / 1000.0, 6) for t in self.beats_ms)

    @property
    def downbeats_sec(self) -> tuple[float, ...]:
        """Converte downbeats_ms para segundos."""
        return tuple(round(t / 1000.0, 6) for t in self.downbeats_ms)

    @property
    def onsets_sec(self) -> tuple[float, ...]:
        """Converte onsets_ms para segundos."""
        return tuple(round(t / 1000.0, 6) for t in self.onsets_ms)

    def to_dict(self) -> dict[str, list[float]]:
        """Serializa os timestamps em ms para JSON."""
        return {
            "beats_ms": list(self.beats_ms),
            "downbeats_ms": list(self.downbeats_ms),
            "onsets_ms": list(self.onsets_ms),
        }

    @classmethod
    def from_dict(cls, payload: dict[str, Any]) -> SyntheticGroundTruth:
        """Reconstrói SyntheticGroundTruth a partir de dicionário JSON."""
        return cls(
            beats_ms=tuple(float(v) for v in payload.get("beats_ms", [])),
            downbeats_ms=tuple(float(v) for v in payload.get("downbeats_ms", [])),
            onsets_ms=tuple(float(v) for v in payload.get("onsets_ms", [])),
        )


@dataclass(frozen=True, slots=True)
class SyntheticTrackMetadata:
    """Metadados objetivos e musicais da faixa sintética gerada."""

    track_id: str
    seed: int
    sample_rate: int
    num_samples: int
    duration_sec: float
    bpm: float
    time_signature: TimeSignature
    beats_per_bar: int
    lead_in_ms: float
    swing_ratio: float
    root_midi: int
    scale_name: str
    style_preset: str
    sections: tuple[SectionSpec, ...]
    instrument_event_counts: dict[str, int]
    waveform_sha256: str

    def to_dict(self) -> dict[str, Any]:
        """Serializa metadados completos para gravação em JSON / manifest."""
        return {
            "track_id": self.track_id,
            "seed": self.seed,
            "sample_rate": self.sample_rate,
            "num_samples": self.num_samples,
            "duration_sec": round(self.duration_sec, 6),
            "bpm": round(self.bpm, 4),
            "time_signature": self.time_signature,
            "beats_per_bar": self.beats_per_bar,
            "lead_in_ms": round(self.lead_in_ms, 4),
            "swing_ratio": round(self.swing_ratio, 4),
            "root_midi": self.root_midi,
            "scale_name": self.scale_name,
            "style_preset": self.style_preset,
            "sections": [sec.to_dict() for sec in self.sections],
            "instrument_event_counts": dict(self.instrument_event_counts),
            "waveform_sha256": self.waveform_sha256,
        }


@dataclass(frozen=True, slots=True)
class SyntheticTrack:
    """Resultado autocontido de uma faixa sintética pronta para extração Log-Mel."""

    waveform: torch.Tensor
    ground_truth: SyntheticGroundTruth
    metadata: SyntheticTrackMetadata

    def to_annotation_dict(self) -> dict[str, Any]:
        """Gera dicionário unificado de metadados + ground-truth + máscaras de loss."""
        return {
            **self.metadata.to_dict(),
            "has_beat": True,
            "has_downbeat": True,
            "has_onset": True,
            "ground_truth": self.ground_truth.to_dict(),
        }


def _midi_to_hz(midi_note: float) -> float:
    return 440.0 * (2.0 ** ((midi_note - 69.0) / 12.0))


def _scale_degree_to_midi(root_midi: int, scale: tuple[int, ...], degree: int) -> int:
    octave, idx = divmod(degree, len(scale))
    return root_midi + 12 * octave + scale[idx]


def _fast_percussive_envelope(
    num_samples: int,
    sample_rate: int,
    decay_tau_sec: float,
    *,
    attack_sec: float = 0.0006,
) -> np.ndarray:
    """Envelope causal com ataque imediato em sample 0 (zero atraso de onset)."""
    if num_samples <= 0:
        return np.empty(0, dtype=np.float64)
    t = np.arange(num_samples, dtype=np.float64) / float(sample_rate)
    env = np.exp(-t / max(decay_tau_sec, 1e-4))
    attack_samples = max(1, min(num_samples, int(round(attack_sec * sample_rate))))
    if attack_samples > 1:
        # Começa acima de zero já na primeira amostra e atinge 1.0 em < 1 ms
        env[:attack_samples] *= np.linspace(0.25, 1.0, attack_samples, dtype=np.float64)
    # Fade-out curto na cauda para eliminar cliques de truncamento
    tail = min(max(4, int(round(0.003 * sample_rate))), num_samples // 4)
    if tail > 1:
        env[-tail:] *= np.linspace(1.0, 0.0, tail, dtype=np.float64)
    return env


def _adsr_envelope(
    num_samples: int,
    sample_rate: int,
    *,
    attack_sec: float = 0.002,
    decay_sec: float = 0.05,
    sustain_level: float = 0.65,
    release_sec: float = 0.015,
) -> np.ndarray:
    """Envelope ADSR causal iniciando imediatamente em sample 0."""
    if num_samples <= 0:
        return np.empty(0, dtype=np.float64)

    env = np.full(num_samples, sustain_level, dtype=np.float64)
    a_len = max(1, min(num_samples, int(round(attack_sec * sample_rate))))
    d_len = max(1, min(max(0, num_samples - a_len), int(round(decay_sec * sample_rate))))
    r_len = max(1, min(num_samples // 3, int(round(release_sec * sample_rate))))

    env[:a_len] = np.linspace(0.2, 1.0, a_len, dtype=np.float64)
    if d_len > 0 and a_len < num_samples:
        end_d = min(num_samples, a_len + d_len)
        env[a_len:end_d] = np.linspace(1.0, sustain_level, end_d - a_len, dtype=np.float64)
    if r_len > 1:
        env[-r_len:] *= np.linspace(1.0, 0.0, r_len, dtype=np.float64)
    return env


def _peak_normalize_voice(voice: np.ndarray) -> np.ndarray:
    if voice.size == 0:
        return voice
    peak = float(np.max(np.abs(voice)))
    if peak > 1e-8:
        return voice / peak
    return voice


def _synth_kick(
    sample_rate: int,
    *,
    f_start_hz: float,
    f_end_hz: float,
    decay_sec: float,
    click_gain: float,
) -> np.ndarray:
    """Sintetiza bumbo (kick) com pitch sweep exponencial + clique de ataque."""
    num_samples = max(64, int(round((decay_sec * 3.2) * sample_rate)))
    t = np.arange(num_samples, dtype=np.float64) / float(sample_rate)

    freq_t = f_end_hz + (f_start_hz - f_end_hz) * np.exp(-t / 0.028)
    phase = 2.0 * math.pi * np.cumsum(freq_t) / float(sample_rate)
    body_env = _fast_percussive_envelope(num_samples, sample_rate, decay_sec, attack_sec=0.0005)
    body = np.tanh(1.85 * np.sin(phase)) * body_env

    nyquist = 0.5 * sample_rate
    click_freq = min(1_600.0, 0.42 * nyquist)
    click_env = np.exp(-t / 0.0035)
    click = click_gain * np.sin(2.0 * math.pi * click_freq * t) * click_env

    return _peak_normalize_voice(body + click)


def _synth_snare(
    rng: np.random.Generator,
    sample_rate: int,
    *,
    body_hz: float,
    decay_sec: float,
    tone_mix: float,
) -> np.ndarray:
    """Sintetiza caixa (snare): ruído passa-banda pré-filtrado + corpo tonal."""
    num_samples = max(64, int(round((decay_sec * 3.0) * sample_rate)))
    t = np.arange(num_samples, dtype=np.float64) / float(sample_rate)
    nyquist = 0.5 * sample_rate

    raw_noise = rng.standard_normal(num_samples)
    low_hz = min(1_100.0, 0.28 * nyquist)
    high_hz = min(7_200.0, 0.88 * nyquist)
    if high_hz > low_hz + 200.0:
        sos = signal.butter(2, [low_hz, high_hz], btype="bandpass", fs=sample_rate, output="sos")
        filtered_noise = signal.sosfilt(sos, raw_noise)
    else:
        filtered_noise = raw_noise

    # Envelope aplicado APÓS o filtro para garantir zero atraso de grupo no ataque
    noise_env = _fast_percussive_envelope(num_samples, sample_rate, decay_sec, attack_sec=0.0005)
    wires = _peak_normalize_voice(filtered_noise) * noise_env

    freq_t = (body_hz * 0.72) + (body_hz * 0.55) * np.exp(-t / 0.018)
    phase = 2.0 * math.pi * np.cumsum(freq_t) / float(sample_rate)
    body_env = _fast_percussive_envelope(num_samples, sample_rate, decay_sec * 0.45, attack_sec=0.0004)
    body = np.sin(phase) * body_env

    return _peak_normalize_voice((1.0 - tone_mix) * wires + tone_mix * body)


def _synth_hihat(
    rng: np.random.Generator,
    sample_rate: int,
    *,
    base_hz: float,
    decay_sec: float,
) -> np.ndarray:
    """Sintetiza chimbal (closed ou open) com parciais metálicos inarmônicos + passa-alta."""
    num_samples = max(48, int(round((decay_sec * 3.2) * sample_rate)))
    t = np.arange(num_samples, dtype=np.float64) / float(sample_rate)
    nyquist = 0.5 * sample_rate

    ratios = (1.0, 1.4471, 1.6170, 1.9265, 2.5028, 2.6637)
    metallic = np.zeros(num_samples, dtype=np.float64)
    for ratio in ratios:
        freq = base_hz * ratio
        if freq < 0.90 * nyquist:
            metallic += np.sign(np.sin(2.0 * math.pi * freq * t))

    excitation = 0.55 * _peak_normalize_voice(metallic) + 0.45 * rng.standard_normal(num_samples)
    hp_cutoff = min(5_600.0, 0.68 * nyquist)
    sos = signal.butter(2, hp_cutoff, btype="highpass", fs=sample_rate, output="sos")
    bright = signal.sosfilt(sos, excitation)

    env = _fast_percussive_envelope(num_samples, sample_rate, decay_sec, attack_sec=0.0003)
    return _peak_normalize_voice(bright) * env


def _bandlimited_saw(
    freq_hz: float,
    num_samples: int,
    sample_rate: int,
    *,
    max_harmonics: int = 12,
) -> np.ndarray:
    """Dente-de-serra aditiva estritamente limitada em banda (sem aliasing)."""
    t = np.arange(num_samples, dtype=np.float64) / float(sample_rate)
    nyquist = 0.5 * sample_rate
    wave = np.zeros(num_samples, dtype=np.float64)
    for k in range(1, max_harmonics + 1):
        harmonic_hz = freq_hz * k
        if harmonic_hz >= 0.92 * nyquist:
            break
        wave += ((-1.0) ** (k + 1)) * (1.0 / k) * np.sin(2.0 * math.pi * harmonic_hz * t)
    return _peak_normalize_voice(wave)


def _synth_bass_note(
    sample_rate: int,
    *,
    midi_note: int,
    duration_sec: float,
    cutoff_hz: float,
) -> np.ndarray:
    """Sintetiza nota de baixo com fundamental + harmônicos filtrados e ataque limpo."""
    num_samples = max(64, int(round(duration_sec * sample_rate)))
    freq_hz = _midi_to_hz(float(midi_note))
    nyquist = 0.5 * sample_rate

    t = np.arange(num_samples, dtype=np.float64) / float(sample_rate)
    saw = _bandlimited_saw(freq_hz, num_samples, sample_rate, max_harmonics=10)
    sub = np.sin(2.0 * math.pi * freq_hz * t)
    raw = 0.62 * saw + 0.38 * sub

    safe_cutoff = min(max(120.0, cutoff_hz), 0.85 * nyquist)
    sos = signal.butter(2, safe_cutoff, btype="lowpass", fs=sample_rate, output="sos")
    filtered = _peak_normalize_voice(signal.sosfilt(sos, raw))

    env = _adsr_envelope(
        num_samples,
        sample_rate,
        attack_sec=0.0022,
        decay_sec=min(0.08, duration_sec * 0.35),
        sustain_level=0.62,
        release_sec=min(0.018, duration_sec * 0.2),
    )
    return _peak_normalize_voice(filtered * env)


def _synth_chord_stab(
    sample_rate: int,
    *,
    midi_notes: tuple[int, ...],
    duration_sec: float,
    cutoff_hz: float,
    staccato: bool,
) -> np.ndarray:
    """Sintetiza acorde polifônico estilo órgão/synth vitral com leve detune."""
    effective_dur = duration_sec * (0.48 if staccato else 0.92)
    num_samples = max(64, int(round(effective_dur * sample_rate)))
    nyquist = 0.5 * sample_rate

    chord_wave = np.zeros(num_samples, dtype=np.float64)
    for note in midi_notes:
        for detune_cents in (-5.0, 5.0):
            freq = _midi_to_hz(float(note) + detune_cents / 100.0)
            if freq < 0.88 * nyquist:
                chord_wave += _bandlimited_saw(freq, num_samples, sample_rate, max_harmonics=8)

    safe_cutoff = min(max(450.0, cutoff_hz), 0.88 * nyquist)
    sos = signal.butter(2, safe_cutoff, btype="lowpass", fs=sample_rate, output="sos")
    filtered = _peak_normalize_voice(signal.sosfilt(sos, chord_wave))

    env = _adsr_envelope(
        num_samples,
        sample_rate,
        attack_sec=0.0025,
        decay_sec=min(0.12, effective_dur * 0.45),
        sustain_level=0.45 if staccato else 0.70,
        release_sec=min(0.025, effective_dur * 0.25),
    )
    return _peak_normalize_voice(filtered * env)


def _synth_arp_note(
    sample_rate: int,
    *,
    midi_note: int,
    duration_sec: float,
    fm_index: float,
) -> np.ndarray:
    """Sintetiza nota cristalina de arpejo (FM leve + harmônicos agudos)."""
    num_samples = max(48, int(round(duration_sec * sample_rate)))
    t = np.arange(num_samples, dtype=np.float64) / float(sample_rate)
    freq_hz = _midi_to_hz(float(midi_note))
    nyquist = 0.5 * sample_rate

    mod_freq = min(freq_hz * 2.0, 0.45 * nyquist)
    mod_env = fm_index * np.exp(-t / max(0.05, duration_sec * 0.45))
    carrier = np.sin(2.0 * math.pi * freq_hz * t + mod_env * np.sin(2.0 * math.pi * mod_freq * t))

    shimmer = np.zeros(num_samples, dtype=np.float64)
    if freq_hz * 3.0 < 0.90 * nyquist:
        shimmer += 0.28 * np.sin(2.0 * math.pi * (freq_hz * 3.0) * t)
    if freq_hz * 4.0 < 0.90 * nyquist:
        shimmer += 0.16 * np.sin(2.0 * math.pi * (freq_hz * 4.0) * t)

    env = _fast_percussive_envelope(
        num_samples,
        sample_rate,
        decay_tau_sec=max(0.06, duration_sec * 0.55),
        attack_sec=0.0012,
    )
    return _peak_normalize_voice((carrier + shimmer) * env)


def _plan_sections(total_bars: int, enable_dynamic_sections: bool) -> tuple[SectionSpec, ...]:
    """Planeja seções dinâmicas contrastantes adaptadas à quantidade de compassos."""
    bars = max(1, total_bars)
    if not enable_dynamic_sections or bars <= 2:
        return (
            SectionSpec(
                name="groove",
                start_bar=0,
                num_bars=bars,
                energy_scale=1.0,
                use_kick=True,
                use_snare=True,
                use_hihat=True,
                use_bass=True,
                use_chords=True,
                use_arp=True,
                crescendo=False,
            ),
        )

    if bars <= 5:
        calm_bars = 1
        buildup_bars = 1 if bars >= 4 else 0
        drop_bars = bars - calm_bars - buildup_bars
        specs: list[SectionSpec] = [
            SectionSpec(
                name="calm",
                start_bar=0,
                num_bars=calm_bars,
                energy_scale=0.45,
                use_kick=False,
                use_snare=False,
                use_hihat=False,
                use_bass=True,
                use_chords=True,
                use_arp=True,
            )
        ]
        cursor = calm_bars
        if buildup_bars > 0:
            specs.append(
                SectionSpec(
                    name="buildup",
                    start_bar=cursor,
                    num_bars=buildup_bars,
                    energy_scale=0.82,
                    use_kick=True,
                    use_snare=True,
                    use_hihat=True,
                    use_bass=True,
                    use_chords=False,
                    use_arp=True,
                    crescendo=True,
                )
            )
            cursor += buildup_bars
        specs.append(
            SectionSpec(
                name="drop",
                start_bar=cursor,
                num_bars=drop_bars,
                energy_scale=1.15,
                use_kick=True,
                use_snare=True,
                use_hihat=True,
                use_bass=True,
                use_chords=True,
                use_arp=True,
            )
        )
        return tuple(specs)

    # 6+ compassos: arco completo calm -> groove -> buildup -> drop (-> cooldown se >= 8)
    calm_bars = max(1, bars // 6)
    cooldown_bars = max(1, bars // 6) if bars >= 8 else 0
    remaining = bars - calm_bars - cooldown_bars
    groove_bars = max(1, remaining // 3)
    buildup_bars = max(1, (remaining - groove_bars) // 3)
    drop_bars = max(1, remaining - groove_bars - buildup_bars)

    planned: list[SectionSpec] = []
    cursor = 0

    planned.append(
        SectionSpec(
            name="calm",
            start_bar=cursor,
            num_bars=calm_bars,
            energy_scale=0.44,
            use_kick=False,
            use_snare=False,
            use_hihat=False,
            use_bass=True,
            use_chords=True,
            use_arp=True,
        )
    )
    cursor += calm_bars

    planned.append(
        SectionSpec(
            name="groove",
            start_bar=cursor,
            num_bars=groove_bars,
            energy_scale=0.86,
            use_kick=True,
            use_snare=True,
            use_hihat=True,
            use_bass=True,
            use_chords=True,
            use_arp=False,
        )
    )
    cursor += groove_bars

    planned.append(
        SectionSpec(
            name="buildup",
            start_bar=cursor,
            num_bars=buildup_bars,
            energy_scale=0.88,
            use_kick=True,
            use_snare=True,
            use_hihat=True,
            use_bass=True,
            use_chords=False,
            use_arp=True,
            crescendo=True,
        )
    )
    cursor += buildup_bars

    planned.append(
        SectionSpec(
            name="drop",
            start_bar=cursor,
            num_bars=drop_bars,
            energy_scale=1.15,
            use_kick=True,
            use_snare=True,
            use_hihat=True,
            use_bass=True,
            use_chords=True,
            use_arp=True,
        )
    )
    cursor += drop_bars

    if cooldown_bars > 0:
        planned.append(
            SectionSpec(
                name="cooldown",
                start_bar=cursor,
                num_bars=cooldown_bars,
                energy_scale=0.46,
                use_kick=False,
                use_snare=False,
                use_hihat=True,
                use_bass=True,
                use_chords=True,
                use_arp=True,
            )
        )

    return tuple(planned)


def _section_for_bar(sections: tuple[SectionSpec, ...], bar_idx: int) -> tuple[SectionSpec, float]:
    """Retorna a seção correspondente ao compasso e seu multiplicador dinâmico local."""
    chosen = sections[-1]
    for sec in sections:
        if sec.start_bar <= bar_idx < sec.start_bar + sec.num_bars:
            chosen = sec
            break

    if not chosen.crescendo:
        return chosen, chosen.energy_scale

    denom = max(1, chosen.num_bars)
    progress = float(bar_idx - chosen.start_bar) / float(denom)
    ramped = chosen.energy_scale * (0.72 + 0.42 * progress)
    return chosen, ramped


def _mix_voice_in_place(mix: np.ndarray, start_sample: int, voice: np.ndarray, gain: float) -> bool:
    """Soma buffer de instrumento no mix a partir de start_sample; retorna True se audível."""
    if gain < MIN_AUDIBLE_EVENT_GAIN or start_sample < 0 or start_sample >= mix.shape[0]:
        return False
    avail = min(voice.shape[0], mix.shape[0] - start_sample)
    if avail <= 0:
        return False
    mix[start_sample : start_sample + avail] += gain * voice[:avail]
    return True


def _coalesce_onset_samples(
    raw_onset_samples: list[int],
    *,
    sample_rate: int,
    min_separation_ms: float,
) -> tuple[float, ...]:
    """Ordena e funde ataques simultâneos/muito próximos em timestamps únicos em ms."""
    if not raw_onset_samples:
        return ()

    sorted_samples = sorted(raw_onset_samples)
    min_sep_samples = (
        0
        if min_separation_ms <= 0.0
        else max(1, int(round((min_separation_ms / 1000.0) * sample_rate)))
    )

    kept: list[int] = [sorted_samples[0]]
    for sample_idx in sorted_samples[1:]:
        if sample_idx == kept[-1]:
            continue
        if min_sep_samples > 0 and (sample_idx - kept[-1]) < min_sep_samples:
            continue
        kept.append(sample_idx)

    return tuple(round(idx * 1000.0 / float(sample_rate), 4) for idx in kept)


def _step_time_sec(
    bar_start_sec: float,
    step_in_bar: int,
    beat_dur_sec: float,
    swing_ratio: float,
) -> float:
    """Calcula tempo exato de uma semicolcheia (4 subdivisões/beat), incluindo swing."""
    step_dur = beat_dur_sec * 0.25
    swing_offset = (swing_ratio * step_dur) if (step_in_bar % 2 == 1) else 0.0
    return bar_start_sec + step_in_bar * step_dur + swing_offset


def _drum_steps_for_bar(
    *,
    beats_per_bar: int,
    style_preset: str,
    is_buildup_end: bool,
    rng: np.random.Generator,
) -> tuple[dict[int, float], dict[int, float], dict[int, tuple[float, bool]]]:
    """Define steps (semicolcheias) de kick, snare e hi-hat (gain, is_open) em 1 compasso."""
    total_steps = beats_per_bar * 4
    kicks: dict[int, float] = {}
    snares: dict[int, float] = {}
    hihats: dict[int, tuple[float, bool]] = {}

    if beats_per_bar == 4:
        if style_preset == "four_on_the_floor":
            kicks = {0: 1.0, 4: 0.90, 8: 0.94, 12: 0.90}
            snares = {4: 0.88, 12: 0.92}
            for s in range(0, total_steps, 2):
                is_open = s in (2, 10)
                hihats[s] = (0.58 if s % 4 == 0 else 0.72, is_open)
        elif style_preset == "syncopated_groove":
            kicks = {0: 1.0, 6: 0.76, 10: 0.86}
            snares = {4: 0.92, 9: 0.36, 12: 0.95}
            for s in range(0, total_steps, 2):
                hihats[s] = (0.62 if s % 4 == 0 else 0.48, s == 14)
        elif style_preset == "gothic_halftime":
            kicks = {0: 1.0, 3: 0.68, 10: 0.82}
            snares = {8: 1.0, 15: 0.42}
            for s in range(0, total_steps, 2):
                hihats[s] = (0.55 if s % 4 == 0 else 0.42, s == 6)
        else:  # driving_breakbeat
            kicks = {0: 1.0, 7: 0.74, 10: 0.88}
            snares = {4: 0.92, 12: 0.95, 14: 0.46}
            for s in range(total_steps):
                if s % 2 == 0 or s in (3, 11):
                    hihats[s] = (0.56 if s % 4 == 0 else 0.38, s == 14)
    else:
        # Compassos ternários 3/4 (12 semicolcheias por compasso)
        if style_preset == "gothic_waltz":
            kicks = {0: 1.0}
            snares = {4: 0.76, 8: 0.78}
            for s in range(0, total_steps, 2):
                hihats[s] = (0.62 if s == 0 else 0.46, s == 10)
        elif style_preset == "triple_march":
            kicks = {0: 1.0, 6: 0.72}
            snares = {4: 0.84, 8: 0.90, 10: 0.45}
            for s in range(0, total_steps, 2):
                hihats[s] = (0.58, False)
        else:  # arpeggiated_triple
            kicks = {0: 1.0, 8: 0.68}
            snares = {4: 0.86}
            for s in range(total_steps):
                if s % 2 == 0:
                    hihats[s] = (0.52 if s % 4 == 0 else 0.38, s == 6)

    # Variação determinística sutil entre compassos
    if float(rng.random()) < 0.25:
        pickup_step = total_steps - 2
        kicks.setdefault(pickup_step, 0.62)

    # Virada (snare roll) no fim do buildup para marcar transição pro drop
    if is_buildup_end:
        half = total_steps // 2
        for idx, step in enumerate(range(half, total_steps)):
            snares[step] = 0.45 + 0.50 * (idx / max(1, total_steps - half - 1))

    return kicks, snares, hihats


def generate_synthetic_track(
    config: SyntheticTrackConfig | None = None,
    *,
    seed: int | None = None,
) -> SyntheticTrack:
    """Sintetiza uma faixa musical multi-timbre determinística com ground-truth exato em ms."""
    if config is None:
        cfg = SyntheticTrackConfig(seed=42 if seed is None else seed)
    elif seed is not None and seed != config.seed:
        cfg = SyntheticTrackConfig(
            seed=seed,
            duration_sec=config.duration_sec,
            sample_rate=config.sample_rate,
            bpm=config.bpm,
            time_signature=config.time_signature,
            lead_in_sec=config.lead_in_sec,
            swing_ratio=config.swing_ratio,
            enable_dynamic_sections=config.enable_dynamic_sections,
            add_ambient_noise=config.add_ambient_noise,
            noise_floor_db=config.noise_floor_db,
            min_onset_separation_ms=config.min_onset_separation_ms,
            normalize=config.normalize,
            target_rms=config.target_rms,
            max_peak=config.max_peak,
            track_id=config.track_id,
        )
    else:
        cfg = config

    rng = np.random.default_rng(cfg.seed)
    sr = cfg.sample_rate
    num_samples = int(round(cfg.duration_sec * sr))

    bpm = float(cfg.bpm) if cfg.bpm is not None else float(rng.uniform(MIN_BPM, MAX_BPM))
    time_sig: TimeSignature = (
        cfg.time_signature
        if cfg.time_signature is not None
        else ("4/4" if float(rng.random()) < 0.68 else "3/4")
    )
    beats_per_bar = 4 if time_sig == "4/4" else 3

    max_default_lead = min(1.0, max(0.15, cfg.duration_sec * 0.12))
    lead_in_sec = (
        float(cfg.lead_in_sec)
        if cfg.lead_in_sec is not None
        else float(rng.uniform(0.15, max_default_lead))
    )

    if cfg.swing_ratio is not None:
        swing_ratio = float(cfg.swing_ratio)
    else:
        swing_ratio = 0.0 if float(rng.random()) < 0.70 else float(rng.uniform(0.04, 0.15))

    scale_names = tuple(_SCALES.keys())
    scale_name = scale_names[int(rng.integers(0, len(scale_names)))]
    scale = _SCALES[scale_name]
    root_midi = int(rng.integers(36, 46))  # C2..A2
    progression = _PROGRESSIONS[int(rng.integers(0, len(_PROGRESSIONS)))]

    presets = _STYLE_PRESETS_4_4 if beats_per_bar == 4 else _STYLE_PRESETS_3_4
    style_preset = presets[int(rng.integers(0, len(presets)))]

    beat_dur_sec = 60.0 / bpm
    bar_dur_sec = beat_dur_sec * beats_per_bar
    usable_dur_sec = max(0.0, cfg.duration_sec - lead_in_sec)
    total_bars = max(1, int(math.ceil(usable_dur_sec / bar_dur_sec)))
    sections = _plan_sections(total_bars, cfg.enable_dynamic_sections)

    # Pré-sintetiza timbres percussivos parametrizados pela seed (rápido e consistente na faixa)
    kick_voice = _synth_kick(
        sr,
        f_start_hz=float(rng.uniform(135.0, 180.0)),
        f_end_hz=float(rng.uniform(44.0, 60.0)),
        decay_sec=float(rng.uniform(0.14, 0.23)),
        click_gain=float(rng.uniform(0.22, 0.42)),
    )
    snare_voice = _synth_snare(
        rng,
        sr,
        body_hz=float(rng.uniform(175.0, 235.0)),
        decay_sec=float(rng.uniform(0.10, 0.17)),
        tone_mix=float(rng.uniform(0.28, 0.46)),
    )
    hat_base_hz = float(rng.uniform(330.0, 450.0))
    closed_hat_voice = _synth_hihat(
        rng,
        sr,
        base_hz=hat_base_hz,
        decay_sec=float(rng.uniform(0.028, 0.052)),
    )
    open_hat_voice = _synth_hihat(
        rng,
        sr,
        base_hz=hat_base_hz,
        decay_sec=float(rng.uniform(0.14, 0.23)),
    )

    bass_cutoff_hz = float(rng.uniform(210.0, 460.0))
    chord_cutoff_hz = float(rng.uniform(1_100.0, 2_600.0))
    arp_fm_index = float(rng.uniform(0.7, 1.8))
    arp_direction = int(rng.integers(0, 3))  # 0=up, 1=down, 2=ping-pong

    # Cache local de notas tonais para síntese rápida em faixas longas
    bass_cache: dict[tuple[int, int], np.ndarray] = {}
    chord_cache: dict[tuple[tuple[int, ...], int, bool], np.ndarray] = {}
    arp_cache: dict[tuple[int, int], np.ndarray] = {}

    mix = np.zeros(num_samples, dtype=np.float64)
    beats_ms_list: list[float] = []
    downbeats_ms_list: list[float] = []
    raw_onset_samples: list[int] = []
    instrument_counts: dict[str, int] = {
        "kick": 0,
        "snare": 0,
        "hihat": 0,
        "bass": 0,
        "chords": 0,
        "arp": 0,
    }

    # 1. Grade exata de beats e downbeats
    total_possible_beats = total_bars * beats_per_bar + 2
    for beat_idx in range(total_possible_beats):
        beat_time_sec = lead_in_sec + beat_idx * beat_dur_sec
        beat_sample = int(round(beat_time_sec * sr))
        if beat_sample >= num_samples:
            break
        ts_ms = round(beat_sample * 1000.0 / float(sr), 4)
        beats_ms_list.append(ts_ms)
        if beat_idx % beats_per_bar == 0:
            downbeats_ms_list.append(ts_ms)

    # 2. Renderização compasso a compasso dos 5 grupos de timbres
    for bar_idx in range(total_bars):
        bar_start_sec = lead_in_sec + bar_idx * bar_dur_sec
        if int(round(bar_start_sec * sr)) >= num_samples:
            break

        section, dyn_scale = _section_for_bar(sections, bar_idx)
        is_buildup_end = (
            section.name == "buildup" and bar_idx == (section.start_bar + section.num_bars - 1)
        )
        degree = progression[bar_idx % len(progression)]

        # Acorde diatônico (uma oitava acima do baixo)
        chord_midis = (
            _scale_degree_to_midi(root_midi + 12, scale, degree),
            _scale_degree_to_midi(root_midi + 12, scale, degree + 2),
            _scale_degree_to_midi(root_midi + 12, scale, degree + 4),
        )

        kicks, snares, hihats = _drum_steps_for_bar(
            beats_per_bar=beats_per_bar,
            style_preset=style_preset,
            is_buildup_end=is_buildup_end,
            rng=rng,
        )

        # Percussão: Kick, Snare, Hi-Hat
        if section.use_kick:
            for step, vel in kicks.items():
                ev_sec = _step_time_sec(bar_start_sec, step, beat_dur_sec, swing_ratio)
                ev_sample = int(round(ev_sec * sr))
                accent = 1.12 if step == 0 else 1.0
                gain = 0.88 * dyn_scale * vel * accent
                if _mix_voice_in_place(mix, ev_sample, kick_voice, gain):
                    raw_onset_samples.append(ev_sample)
                    instrument_counts["kick"] += 1

        if section.use_snare:
            for step, vel in snares.items():
                ev_sec = _step_time_sec(bar_start_sec, step, beat_dur_sec, swing_ratio)
                ev_sample = int(round(ev_sec * sr))
                gain = 0.72 * dyn_scale * vel
                if _mix_voice_in_place(mix, ev_sample, snare_voice, gain):
                    raw_onset_samples.append(ev_sample)
                    instrument_counts["snare"] += 1

        if section.use_hihat:
            for step, (vel, is_open) in hihats.items():
                ev_sec = _step_time_sec(bar_start_sec, step, beat_dur_sec, swing_ratio)
                ev_sample = int(round(ev_sec * sr))
                voice = open_hat_voice if is_open else closed_hat_voice
                gain = 0.36 * dyn_scale * vel
                if _mix_voice_in_place(mix, ev_sample, voice, gain):
                    raw_onset_samples.append(ev_sample)
                    instrument_counts["hihat"] += 1

        # Baixo (Bass): notas nos beats em groove/drop, ou nota longa na cabeça em calm/cooldown
        if section.use_bass:
            bass_root = _scale_degree_to_midi(root_midi, scale, degree)
            bass_fifth = _scale_degree_to_midi(root_midi, scale, degree + 4)
            if section.name in ("calm", "cooldown"):
                bass_pattern = [(0, bass_root, bar_dur_sec * 0.90, 0.78)]
            else:
                bass_pattern = []
                for b in range(beats_per_bar):
                    note = bass_root if b in (0, 2) else (bass_fifth if b == 1 else bass_root + 12)
                    vel = 0.95 if b == 0 else 0.75
                    bass_pattern.append((b * 4, note, beat_dur_sec * 0.85, vel))

            for step, midi_note, note_dur, vel in bass_pattern:
                ev_sec = _step_time_sec(bar_start_sec, step, beat_dur_sec, swing_ratio)
                ev_sample = int(round(ev_sec * sr))
                dur_key = int(round(note_dur * 1000.0))
                cache_key = (midi_note, dur_key)
                if cache_key not in bass_cache:
                    bass_cache[cache_key] = _synth_bass_note(
                        sr,
                        midi_note=midi_note,
                        duration_sec=note_dur,
                        cutoff_hz=bass_cutoff_hz,
                    )
                gain = 0.56 * dyn_scale * vel
                if _mix_voice_in_place(mix, ev_sample, bass_cache[cache_key], gain):
                    raw_onset_samples.append(ev_sample)
                    instrument_counts["bass"] += 1

        # Acordes (Chords): sustentados em calm/cooldown; stabs rítmicos em groove/drop
        if section.use_chords:
            if section.name in ("calm", "cooldown"):
                chord_hits = [(0, bar_dur_sec * 0.95, False, 0.82)]
            elif section.name == "drop":
                chord_hits = [(0, beat_dur_sec, True, 0.95)]
                if beats_per_bar == 4:
                    chord_hits.append((8, beat_dur_sec, True, 0.82))
                else:
                    chord_hits.append((8, beat_dur_sec * 0.8, True, 0.75))
            else:
                chord_hits = [(0, beat_dur_sec * 1.8, False, 0.80)]

            for step, ch_dur, staccato, vel in chord_hits:
                ev_sec = _step_time_sec(bar_start_sec, step, beat_dur_sec, swing_ratio)
                ev_sample = int(round(ev_sec * sr))
                ch_key = (chord_midis, int(round(ch_dur * 1000.0)), staccato)
                if ch_key not in chord_cache:
                    chord_cache[ch_key] = _synth_chord_stab(
                        sr,
                        midi_notes=chord_midis,
                        duration_sec=ch_dur,
                        cutoff_hz=chord_cutoff_hz,
                        staccato=staccato,
                    )
                gain = 0.44 * dyn_scale * vel
                if _mix_voice_in_place(mix, ev_sample, chord_cache[ch_key], gain):
                    raw_onset_samples.append(ev_sample)
                    instrument_counts["chords"] += 1

        # Arpejos (Arp): colcheias (step 2) ou semicolcheias em drop/buildup
        if section.use_arp:
            arp_notes_pool = (
                chord_midis[0] + 12,
                chord_midis[1] + 12,
                chord_midis[2] + 12,
                chord_midis[0] + 24,
            )
            if arp_direction == 1:
                ordered_pool = tuple(reversed(arp_notes_pool))
            elif arp_direction == 2:
                ordered_pool = arp_notes_pool + (arp_notes_pool[2], arp_notes_pool[1])
            else:
                ordered_pool = arp_notes_pool

            step_stride = 1 if section.name == "drop" else 2
            arp_note_dur = beat_dur_sec * (0.28 if step_stride == 1 else 0.48)
            dur_key = int(round(arp_note_dur * 1000.0))

            for idx, step in enumerate(range(0, beats_per_bar * 4, step_stride)):
                ev_sec = _step_time_sec(bar_start_sec, step, beat_dur_sec, swing_ratio)
                ev_sample = int(round(ev_sec * sr))
                midi_note = ordered_pool[idx % len(ordered_pool)]
                arp_key = (midi_note, dur_key)
                if arp_key not in arp_cache:
                    arp_cache[arp_key] = _synth_arp_note(
                        sr,
                        midi_note=midi_note,
                        duration_sec=arp_note_dur,
                        fm_index=arp_fm_index,
                    )
                accent = 1.0 if step % 4 == 0 else 0.78
                gain = 0.34 * dyn_scale * accent
                if _mix_voice_in_place(mix, ev_sample, arp_cache[arp_key], gain):
                    raw_onset_samples.append(ev_sample)
                    instrument_counts["arp"] += 1

    # 3. Ambiência curta determinística (eco multi-tap causal após ataque -> preserva onsets!)
    lead_in_samples = int(round(lead_in_sec * sr))
    tap1 = int(round(0.037 * sr))
    tap2 = int(round(0.071 * sr))
    wet = mix.copy()
    if tap1 < num_samples:
        wet[tap1:] += 0.11 * mix[:-tap1]
    if tap2 < num_samples:
        wet[tap2:] += 0.06 * mix[:-tap2]
    mix = wet

    # 4. Piso de ruído sutil apenas após o lead-in (preservando silêncio limpo antes do 1º beat)
    if cfg.add_ambient_noise:
        noise_db = (
            float(cfg.noise_floor_db)
            if cfg.noise_floor_db is not None
            else float(rng.uniform(-46.0, -36.0))
        )
        noise_amp = 10.0 ** (noise_db / 20.0)
        start_noise = min(lead_in_samples, num_samples)
        if start_noise < num_samples:
            mix[start_noise:] += noise_amp * rng.standard_normal(num_samples - start_noise)

    raw_tensor = torch.from_numpy(mix.astype(np.float32)).unsqueeze(0)
    waveform = (
        normalize_waveform(raw_tensor, target_rms=cfg.target_rms, max_peak=cfg.max_peak)
        if cfg.normalize
        else raw_tensor.contiguous()
    )

    waveform_bytes = waveform.numpy().tobytes()
    waveform_sha256 = hashlib.sha256(waveform_bytes).hexdigest()

    onsets_ms = _coalesce_onset_samples(
        raw_onset_samples,
        sample_rate=sr,
        min_separation_ms=cfg.min_onset_separation_ms,
    )
    ground_truth = SyntheticGroundTruth(
        beats_ms=tuple(beats_ms_list),
        downbeats_ms=tuple(downbeats_ms_list),
        onsets_ms=onsets_ms,
    )

    resolved_track_id = (
        cfg.track_id.strip() if cfg.track_id is not None else f"synth_{cfg.seed:06d}"
    )
    actual_lead_in_ms = (
        beats_ms_list[0] if beats_ms_list else round(lead_in_samples * 1000.0 / float(sr), 4)
    )

    metadata = SyntheticTrackMetadata(
        track_id=resolved_track_id,
        seed=cfg.seed,
        sample_rate=sr,
        num_samples=num_samples,
        duration_sec=float(num_samples) / float(sr),
        bpm=bpm,
        time_signature=time_sig,
        beats_per_bar=beats_per_bar,
        lead_in_ms=actual_lead_in_ms,
        swing_ratio=swing_ratio,
        root_midi=root_midi,
        scale_name=scale_name,
        style_preset=style_preset,
        sections=sections,
        instrument_event_counts=instrument_counts,
        waveform_sha256=waveform_sha256,
    )
    return SyntheticTrack(waveform=waveform, ground_truth=ground_truth, metadata=metadata)


def save_synthetic_track(track: SyntheticTrack, output_dir: str | Path) -> tuple[Path, Path]:
    """Salva o áudio WAV (PCM_16) e o JSON de ground-truth/metadados em output_dir."""
    out_dir = Path(output_dir)
    out_dir.mkdir(parents=True, exist_ok=True)

    wav_path = out_dir / f"{track.metadata.track_id}.wav"
    json_path = out_dir / f"{track.metadata.track_id}.json"

    samples_1d = track.waveform.squeeze(0).detach().cpu().numpy()
    sf.write(str(wav_path), samples_1d, track.metadata.sample_rate, subtype="PCM_16")

    file_sha256 = hashlib.sha256(wav_path.read_bytes()).hexdigest()
    payload = track.to_annotation_dict()
    payload["audio_file"] = wav_path.name
    payload["audio_sha256"] = file_sha256

    json_path.write_text(json.dumps(payload, indent=2, ensure_ascii=False), encoding="utf-8")
    return wav_path, json_path


def generate_synthetic_dataset(
    num_tracks: int,
    *,
    base_seed: int = 10_000,
    sample_rate: int = DEFAULT_SAMPLE_RATE,
    duration_range_sec: tuple[float, float] = (14.0, 24.0),
    bpm_range: tuple[float, float] = (MIN_BPM, MAX_BPM),
    output_dir: str | Path | None = None,
) -> list[SyntheticTrack]:
    """Gera coleção estratificada cobrindo todo o espectro de BPM e compassos 3/4 e 4/4."""
    if num_tracks < 1:
        raise ValueError(f"num_tracks deve ser >= 1; recebido: {num_tracks}")
    if base_seed < 0:
        raise ValueError(f"base_seed deve ser >= 0; recebido: {base_seed}")
    min_dur, max_dur = duration_range_sec
    if min_dur < 2.0 or max_dur < min_dur or max_dur > 300.0:
        raise ValueError(f"duration_range_sec inválido: {duration_range_sec}")
    low_bpm, high_bpm = bpm_range
    if low_bpm < MIN_BPM or high_bpm > MAX_BPM or high_bpm < low_bpm:
        raise ValueError(f"bpm_range deve estar dentro de [{MIN_BPM}, {MAX_BPM}]: {bpm_range}")

    tracks: list[SyntheticTrack] = []
    for idx in range(num_tracks):
        track_seed = base_seed + idx
        slot_rng = np.random.default_rng(track_seed)

        # Estratificação uniforme de BPM em sub-intervalos para evitar buracos na distribuição
        bin_low = low_bpm + (high_bpm - low_bpm) * (idx / float(num_tracks))
        bin_high = low_bpm + (high_bpm - low_bpm) * ((idx + 1) / float(num_tracks))
        bpm = float(slot_rng.uniform(bin_low, bin_high))

        # Estratificação determinística ~2/3 em 4/4 e ~1/3 em 3/4 (garantindo ambos se num_tracks >= 2)
        if num_tracks == 2:
            time_sig: TimeSignature = "4/4" if idx == 0 else "3/4"
        else:
            time_sig = "3/4" if (idx % 3 == 1) else "4/4"

        duration_sec = float(slot_rng.uniform(min_dur, max_dur))
        cfg = SyntheticTrackConfig(
            seed=track_seed,
            duration_sec=duration_sec,
            sample_rate=sample_rate,
            bpm=bpm,
            time_signature=time_sig,
            track_id=f"synth_{idx:04d}_s{track_seed}",
        )
        track = generate_synthetic_track(cfg)
        if output_dir is not None:
            save_synthetic_track(track, output_dir)
        tracks.append(track)

    return tracks


def _build_cli() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Gera faixas sintéticas determinísticas com ground-truth exato em ms."
    )
    parser.add_argument("--num-tracks", type=int, default=8, help="Quantidade de faixas a gerar.")
    parser.add_argument("--base-seed", type=int, default=10_000, help="Seed base determinística.")
    parser.add_argument(
        "--output-dir",
        type=Path,
        default=Path("ml/datasets/raw/synthetic"),
        help="Diretório de saída para arquivos .wav e .json.",
    )
    return parser


def main(argv: list[str] | None = None) -> int:
    parser = _build_cli()
    args = parser.parse_args(argv)
    tracks = generate_synthetic_dataset(
        args.num_tracks,
        base_seed=args.base_seed,
        output_dir=args.output_dir,
    )
    print(
        json.dumps(
            {
                "generated_tracks": len(tracks),
                "output_dir": str(args.output_dir),
                "bpms": [round(t.metadata.bpm, 2) for t in tracks],
                "time_signatures": [t.metadata.time_signature for t in tracks],
            },
            ensure_ascii=False,
        )
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
