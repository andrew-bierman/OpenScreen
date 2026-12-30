/**
 * Loads the caption track the viewer chose. A browser refuses a `<track>` from another origin and cannot read
 * SRT, so the file is fetched, converted when needed, and shown from a blob that belongs to the page.
 * The rules mirror SubtitleConverter in Sources/CastCore/SubtitleTrack.swift and SubtitleFetchPolicy.swift.
 */
import { utf8ByteLength } from './protocol.mjs';

export const MAX_CAPTION_BYTES = 2_000_000;
const FETCH_TIMEOUT_MS = 20_000;

const TIMESTAMP_RE = /^(\d{2,3}):(\d{2}):(\d{2})[,.](\d{3})$/;
const DISALLOWED_CONTROL_RE = /[\u0000-\u0008\u000a-\u001f\u007f-\u009f]/;
const BLANK_LINE_RE = /^[ \t]*$/;
const SUPPORTED_TAGS = new Set(['b', '/b', 'i', '/i', 'u', '/u']);
const ESCAPES = { '&': '&amp;', '<': '&lt;', '>': '&gt;' };

/** `code` uses the case names of Swift's SubtitleValidationError. The message never contains the address. */
export class CaptionError extends Error {
  constructor(code, line = null) {
    super(line === null ? code : `${code} at line ${line}`);
    this.name = 'CaptionError';
    this.code = code;
    this.line = line;
  }
}

/** The stated format, or the one the file extension implies. Null when the receiver cannot show it. */
export function captionFormat({ url, format }) {
  if (format === 'vtt' || format === 'srt') return format;
  return /\.(vtt|srt)$/i.exec(new URL(url).pathname)?.[1].toLowerCase() ?? null;
}

const escapeText = (text) => text.replace(/[&<>]/g, (character) => ESCAPES[character]);

/** Keeps the styling WebVTT understands, drops `<font>`, and escapes everything else as literal text. */
function cueText(line) {
  // The bounded tag length keeps hostile input linear.
  return line.replace(/<([^<>]{0,255})>|[&<>]/g, (match, content) => {
    if (content === undefined) return ESCAPES[match];
    const tag = content.toLowerCase();
    if (SUPPORTED_TAGS.has(tag)) return `<${tag}>`;
    if (tag === 'font' || tag === '/font' || tag.startsWith('font ')) return '';
    return escapeText(match);
  });
}

function parseTimestamp(raw) {
  const match = TIMESTAMP_RE.exec(raw.replace(/^[ \t]+|[ \t]+$/g, ''));
  if (!match) return null;
  const [hours, minutes, seconds, milliseconds] = match.slice(1).map(Number);
  if (minutes >= 60 || seconds >= 60) return null;
  return {
    milliseconds: (hours * 3_600 + minutes * 60 + seconds) * 1_000 + milliseconds,
    formatted: `${match[1]}:${match[2]}:${match[3]}.${match[4]}`,
  };
}

/** Accepts only `start --> end`, so an SRT file cannot add WebVTT cue settings. */
function parseTimingLine(line) {
  const parts = line.split('-->');
  if (parts.length !== 2) return null;
  const [start, end] = parts.map(parseTimestamp);
  if (!start || !end || start.milliseconds > end.milliseconds) return null;
  return `${start.formatted} --> ${end.formatted}`;
}

function convertBlock(lines, firstLine) {
  const timingIndex = /^\d+$/.test(lines[0]) ? 1 : 0;
  if (timingIndex >= lines.length) throw new CaptionError('malformedSRT', firstLine);
  const timing = parseTimingLine(lines[timingIndex]);
  if (timing === null || timingIndex + 1 >= lines.length) {
    throw new CaptionError('malformedSRT', firstLine + timingIndex);
  }
  const text = [];
  for (let index = timingIndex + 1; index < lines.length; index += 1) {
    if (lines[index].includes('-->') || DISALLOWED_CONTROL_RE.test(lines[index])) {
      throw new CaptionError('malformedSRT', firstLine + index);
    }
    // Removing font tags can empty a line, and a blank line would end the cue early.
    const converted = cueText(lines[index]);
    if (converted) text.push(converted);
  }
  return `\n\n${timing}\n${text.join('\n')}`;
}

export function srtToWebVTT(srt) {
  if (utf8ByteLength(srt) > MAX_CAPTION_BYTES) throw new CaptionError('payloadTooLarge');
  const cues = [];
  let block = [];
  let firstLine = 1;
  const flush = () => {
    if (block.length > 0) cues.push(convertBlock(block, firstLine));
    block = [];
  };
  srt.replace(/^\ufeff/, '').split(/\r\n|\r|\n/).forEach((line, index) => {
    if (BLANK_LINE_RE.test(line)) {
      flush();
      return;
    }
    if (block.length === 0) firstLine = index + 1;
    block.push(line);
  });
  flush();
  if (cues.length === 0) throw new CaptionError('emptyInput');
  return `WEBVTT${cues.join('')}\n`;
}

/** Returns the body as text, giving up as soon as it passes the size limit. */
async function readText(response) {
  const decoder = new TextDecoder('utf-8', { fatal: true });
  const reader = response.body.getReader();
  let size = 0;
  let text = '';
  for (;;) {
    const { done, value } = await reader.read();
    if (done) return text + decoder.decode();
    size += value.byteLength;
    if (size > MAX_CAPTION_BYTES) {
      reader.cancel().catch(() => {});
      throw new CaptionError('payloadTooLarge');
    }
    text += decoder.decode(value, { stream: true });
  }
}

/** Fetches one caption file and returns it as WebVTT. */
export async function fetchCaptions(subtitle, { fetch = globalThis.fetch.bind(globalThis), signal } = {}) {
  const format = captionFormat(subtitle);
  if (format === null) throw new CaptionError('unsupportedFormat');
  // Addresses can be signed, so nothing about this page or its cookies goes with the request.
  const response = await fetch(subtitle.url, { signal, credentials: 'omit', referrerPolicy: 'no-referrer' });
  if (response.status !== 200) throw new CaptionError('badStatus');
  const text = await readText(response);
  if (format === 'srt') return srtToWebVTT(text);
  if (!/^WEBVTT(?:[ \t\r\n]|$)/.test(text)) throw new CaptionError('unsupportedFormat');
  return text;
}

/** Shows at most one caption track. A newer choice always replaces an older one that is still loading. */
export class CaptionLoader {
  #attach;
  #onFailure;
  #fetch;
  #subtitles = [];
  #loading = null;
  #detach = null;

  /** `attach(vtt, subtitle)` puts a track on the video and returns a function that takes it off again. */
  constructor({ attach, onFailure = () => {}, fetch }) {
    this.#attach = attach;
    this.#onFailure = onFailure;
    this.#fetch = fetch;
  }

  show(subtitles, index) {
    this.#subtitles = subtitles;
    return this.select(index);
  }

  /** Resolves once the track is shown, replaced or reported as failed. Never rejects. */
  async select(index) {
    this.#loading?.abort();
    this.#loading = null;
    this.#detach?.();
    this.#detach = null;
    const subtitle = index === null ? undefined : this.#subtitles[index];
    if (!subtitle) return;

    const loading = new AbortController();
    this.#loading = loading;
    const timer = setTimeout(() => loading.abort(), FETCH_TIMEOUT_MS);
    try {
      const vtt = await fetchCaptions(subtitle, { fetch: this.#fetch, signal: loading.signal });
      if (this.#loading === loading) this.#detach = this.#attach(vtt, subtitle);
    } catch {
      // The reason can name a signed address, so it is not logged.
      if (this.#loading === loading) this.#onFailure();
    } finally {
      clearTimeout(timer);
    }
  }
}

/** Puts a WebVTT file on a `<video>` and returns a function that removes it. */
export function attachCaptionTrack(video, vtt, { language }) {
  const address = URL.createObjectURL(new Blob([vtt], { type: 'text/vtt' }));
  const track = document.createElement('track');
  track.kind = 'subtitles';
  track.srclang = language;
  track.src = address;
  // No label: hls.js switches off and empties every labelled subtitle track that it did not make itself.
  video.append(track);
  track.track.mode = 'showing';
  return () => {
    track.remove();
    URL.revokeObjectURL(address);
  };
}
