/**
 * RESONANTIA — Motor Web Audio API (Sprint 5 / Card #6)
 * Responsabilidades:
 * 1. Decodificar e reproduzir trilhas (WAV/MP3/OGG via URL ou Blob) nativamente no navegador,
 *    mantendo o .pck da Godot leve (< 1 MB) e pronto para faixas CC0 e uploads na Sprint 7.
 * 2. Normalizar loudness (RMS com noise gate + peak ceiling + DynamicsCompressorNode suave),
 *    eliminando definitivamente a oscilacao de volume observada na Sprint 1.
 * 3. Fornecer relogio de hardware compensado (currentTime - latency) com suporte a loop e pausa.
 * 4. Executar metrônomo de calibração lookahead (0 ms de jitter) para o modal CALIBRATE AUDIO.
 */

const TARGET_ACTIVE_RMS = 0.24;
const NOISE_GATE_THRESHOLD = 0.008;
const PEAK_CEILING = 0.88;
const MIN_NORM_GAIN = 0.25;
const MAX_NORM_GAIN = 2.8;
const MAX_SAFE_LATENCY_SEC = 0.25;

export class ResonantiaAudioEngine {
  constructor() {
    this._ctx = null;
    this._masterGain = null;
    this._compressor = null;
    this._trackGain = null;

    this._bufferCache = new Map();
    this._currentBuffer = null;
    this._currentNormGain = 1.0;
    this._currentUrl = "";

    this._sourceNode = null;
    this._playing = false;
    this._paused = false;
    this._loop = true;
    this._startedCtxTime = 0;
    this._pausedOffsetSec = 0;
    this._masterVolume = 0.9;
    this._onEndedCallback = null;

    // Estado do metronomo lookahead de calibracao
    this._calibRunning = false;
    this._calibBpm = 120;
    this._calibStartCtxTime = 0;
    this._calibNextBeatIndex = 0;
    this._calibSchedulerId = null;
  }

  async ensureContext() {
    const AudioCtx = window.AudioContext || window.webkitAudioContext;
    if (!AudioCtx) {
      throw new Error("Web Audio API indisponível neste navegador.");
    }
    if (!this._ctx) {
      this._ctx = new AudioCtx({ latencyHint: "interactive" });
      this._trackGain = this._ctx.createGain();
      this._compressor = this._ctx.createDynamicsCompressor();
      this._compressor.threshold.value = -12;
      this._compressor.knee.value = 18;
      this._compressor.ratio.value = 3.0;
      this._compressor.attack.value = 0.004;
      this._compressor.release.value = 0.14;

      this._masterGain = this._ctx.createGain();
      this._masterGain.gain.value = this._masterVolume;

      this._trackGain.connect(this._compressor);
      this._compressor.connect(this._masterGain);
      this._masterGain.connect(this._ctx.destination);
    }
    if (this._ctx.state === "suspended") {
      await this._ctx.resume();
    }
    return this._ctx;
  }

  setOnEnded(callback) {
    this._onEndedCallback = typeof callback === "function" ? callback : null;
  }

  async loadAudioUrl(url) {
    const ctx = await this.ensureContext();
    if (this._bufferCache.has(url)) {
      const cached = this._bufferCache.get(url);
      this._currentBuffer = cached.buffer;
      this._currentNormGain = cached.normGain;
      this._currentUrl = url;
      return cached;
    }

    const response = await fetch(url, { cache: "no-store" });
    if (!response.ok) {
      throw new Error(`Falha ao baixar áudio ${url} (HTTP ${response.status}).`);
    }
    const arrayBuffer = await response.arrayBuffer();
    const decoded = await ctx.decodeAudioData(arrayBuffer);
    const analysis = ResonantiaAudioEngine.analyzeLoudness(decoded);
    const entry = {
      buffer: decoded,
      normGain: analysis.gain,
      durationSec: decoded.duration,
      peak: analysis.peak,
      activeRms: analysis.activeRms,
    };
    this._bufferCache.set(url, entry);
    this._currentBuffer = decoded;
    this._currentNormGain = analysis.gain;
    this._currentUrl = url;
    return entry;
  }

  async loadAudioBlob(blob, cacheKey = "") {
    const ctx = await this.ensureContext();
    const arrayBuffer = await blob.arrayBuffer();
    const decoded = await ctx.decodeAudioData(arrayBuffer);
    const analysis = ResonantiaAudioEngine.analyzeLoudness(decoded);
    const entry = {
      buffer: decoded,
      normGain: analysis.gain,
      durationSec: decoded.duration,
      peak: analysis.peak,
      activeRms: analysis.activeRms,
    };
    if (cacheKey) {
      this._bufferCache.set(cacheKey, entry);
    }
    this._currentBuffer = decoded;
    this._currentNormGain = analysis.gain;
    this._currentUrl = cacheKey || "blob";
    return entry;
  }

  getDurationSec() {
    return this._currentBuffer ? this._currentBuffer.duration : 0;
  }

  isPlaying() {
    return this._playing && !this._paused;
  }

  isPaused() {
    return this._paused;
  }

  getOutputLatencySec() {
    if (!this._ctx) {
      return 0;
    }
    const base = Number.isFinite(this._ctx.baseLatency) ? this._ctx.baseLatency : 0;
    const output = Number.isFinite(this._ctx.outputLatency) ? this._ctx.outputLatency : 0;
    return Math.max(0, Math.min(MAX_SAFE_LATENCY_SEC, base + output));
  }

  async play({ loop = true, offsetSec = 0 } = {}) {
    if (!this._currentBuffer) {
      throw new Error("Nenhum buffer de áudio carregado no ResonantiaAudioEngine.");
    }
    const ctx = await this.ensureContext();
    this._stopSourceOnly();

    const duration = Math.max(0.001, this._currentBuffer.duration);
    const safeOffset = loop
      ? ((offsetSec % duration) + duration) % duration
      : Math.max(0, Math.min(offsetSec, duration));

    const source = ctx.createBufferSource();
    source.buffer = this._currentBuffer;
    source.loop = Boolean(loop);
    if (loop) {
      source.loopStart = 0;
      source.loopEnd = duration;
    }

    this._trackGain.gain.setValueAtTime(this._currentNormGain, ctx.currentTime);
    source.connect(this._trackGain);

    source.onended = () => {
      if (this._sourceNode !== source) {
        return;
      }
      if (!this._loop && this._playing && !this._paused) {
        this._playing = false;
        this._pausedOffsetSec = duration;
        this._sourceNode = null;
        if (this._onEndedCallback) {
          this._onEndedCallback();
        }
      }
    };

    const startTime = ctx.currentTime + 0.012;
    source.start(startTime, safeOffset);

    this._sourceNode = source;
    this._loop = Boolean(loop);
    this._startedCtxTime = startTime - safeOffset;
    this._pausedOffsetSec = safeOffset;
    this._playing = true;
    this._paused = false;
  }

  pause() {
    if (!this._playing || this._paused) {
      return;
    }
    this._pausedOffsetSec = this.getPlaybackTimeSec();
    this._stopSourceOnly();
    this._playing = false;
    this._paused = true;
  }

  async resume() {
    if (!this._paused || !this._currentBuffer) {
      return;
    }
    await this.play({ loop: this._loop, offsetSec: this._pausedOffsetSec });
  }

  stop() {
    this._stopSourceOnly();
    this._playing = false;
    this._paused = false;
    this._pausedOffsetSec = 0;
  }

  getPlaybackTimeSec() {
    if (!this._currentBuffer) {
      return 0;
    }
    const duration = Math.max(0.001, this._currentBuffer.duration);
    if (!this._playing || !this._ctx) {
      return this._pausedOffsetSec;
    }
    const rawElapsed = (this._ctx.currentTime - this._startedCtxTime) - this.getOutputLatencySec();
    if (rawElapsed < 0) {
      return 0;
    }
    if (this._loop) {
      return rawElapsed % duration;
    }
    return Math.min(rawElapsed, duration);
  }

  // =========================================================================
  // Metronomo Lookahead de Alta Precisao para CALIBRATE AUDIO (0ms jitter)
  // =========================================================================

  async startCalibrationMetronome(bpm = 120) {
    const ctx = await this.ensureContext();
    this.stopCalibrationMetronome();

    this._calibBpm = Math.max(60, Math.min(200, bpm));
    this._calibRunning = true;
    this._calibStartCtxTime = ctx.currentTime + 0.08;
    this._calibNextBeatIndex = 0;

    const scheduleAheadSec = 0.14;
    const beatPeriodSec = 60.0 / this._calibBpm;

    const tickScheduler = () => {
      if (!this._calibRunning || !this._ctx) {
        return;
      }
      while (this._calibStartCtxTime + this._calibNextBeatIndex * beatPeriodSec < this._ctx.currentTime + scheduleAheadSec) {
        const beatIdx = this._calibNextBeatIndex;
        const beatCtxTime = this._calibStartCtxTime + beatIdx * beatPeriodSec;
        this._scheduleCalibrationClick(beatCtxTime, beatIdx % 4 === 0);
        this._calibNextBeatIndex += 1;
      }
    };

    tickScheduler();
    this._calibSchedulerId = window.setInterval(tickScheduler, 25);
    return {
      bpm: this._calibBpm,
      beatPeriodSec,
      startCtxTime: this._calibStartCtxTime,
    };
  }

  stopCalibrationMetronome() {
    this._calibRunning = false;
    if (this._calibSchedulerId !== null) {
      window.clearInterval(this._calibSchedulerId);
      this._calibSchedulerId = null;
    }
  }

  getCalibrationElapsedSec() {
    if (!this._calibRunning || !this._ctx) {
      return 0;
    }
    return (this._ctx.currentTime - this._calibStartCtxTime) - this.getOutputLatencySec();
  }

  _scheduleCalibrationClick(whenCtxTime, isDownbeat) {
    if (!this._ctx || !this._masterGain) {
      return;
    }
    const osc = this._ctx.createOscillator();
    const env = this._ctx.createGain();
    osc.type = "triangle";
    osc.frequency.setValueAtTime(isDownbeat ? 987.77 : 659.25, whenCtxTime);

    env.gain.setValueAtTime(0.0001, whenCtxTime);
    env.gain.linearRampToValueAtTime(isDownbeat ? 0.52 : 0.38, whenCtxTime + 0.003);
    env.gain.exponentialRampToValueAtTime(0.0001, whenCtxTime + 0.055);

    osc.connect(env);
    env.connect(this._masterGain);
    osc.start(whenCtxTime);
    osc.stop(whenCtxTime + 0.062);
  }

  _stopSourceOnly() {
    if (this._sourceNode) {
      try {
        this._sourceNode.onended = null;
        this._sourceNode.stop();
        this._sourceNode.disconnect();
      } catch {
        // Ignora erro se source ja tiver finalizado.
      }
      this._sourceNode = null;
    }
  }

  static analyzeLoudness(audioBuffer) {
    let peak = 0;
    let sumSqActive = 0;
    let activeCount = 0;

    const channels = audioBuffer.numberOfChannels;
    const len = audioBuffer.length;
    const step = len > 441000 ? 2 : 1;

    for (let ch = 0; ch < channels; ch += 1) {
      const data = audioBuffer.getChannelData(ch);
      for (let i = 0; i < len; i += step) {
        const absVal = Math.abs(data[i]);
        if (absVal > peak) {
          peak = absVal;
        }
        if (absVal >= NOISE_GATE_THRESHOLD) {
          sumSqActive += absVal * absVal;
          activeCount += 1;
        }
      }
    }

    const activeRms = activeCount > 0 ? Math.sqrt(sumSqActive / activeCount) : 0;
    let gain = 1.0;
    if (activeRms > 0.001) {
      gain = TARGET_ACTIVE_RMS / activeRms;
    }
    if (peak > 0.001 && peak * gain > PEAK_CEILING) {
      gain = PEAK_CEILING / peak;
    }
    gain = Math.max(MIN_NORM_GAIN, Math.min(MAX_NORM_GAIN, gain));

    return { peak, activeRms, gain };
  }
}
