(() => {
  'use strict';
  const scope = '__NAVIGATION_SCOPE__';
  const sent = new Set();
  let reports = 0;
  const limitations = new Set();
  const isHttpProtocol = protocol => protocol === 'http:' || protocol === 'https:';
  const subtitleTrackPattern = /\.(vtt|srt)(\?|#|$)/i;
  const subtitleUrlPath = /\.(vtt|srt)$/i;
  const segmentPath = /\.(ts|m4s|m4f|cmfv|cmfa)$/i;
  const segmentMime = /mp2t/i;
  const mediaPath = /\.(m3u8|mp4|m4v|mov|mpd)$/i;
  const mediaMime = /mpegurl|video\/|dash\+xml/i;
  const controlChars = /[\u0000-\u001F\u007F-\u009F]/g;
  const separatorChars = /[_-]+/g;
  const reportLimitation = limitation => {
    if (limitations.has(limitation)) return;
    limitations.add(limitation);
    window.webkit.messageHandlers.discovery.postMessage({scope, limitation});
  };
  const localMediaLimitation = 'This player uses browser-local media (blob/MSE). Direct TV playback is unavailable.';
  const emitParsed = (url, source, type = '', height = 0) => {
    if (!isHttpProtocol(url.protocol)) {
      if (url.protocol === 'blob:') reportLimitation(localMediaLimitation);
      return;
    }
    if (reports >= 160 || sent.has(url.href)) return;
    sent.add(url.href); reports++;
    window.webkit.messageHandlers.discovery.postMessage({scope, url: url.href, page: location.href, title: document.title.slice(0, 512), source, type: String(type).slice(0, 128), height: Number(height) || 0});
  };
  const emit = (value, source, type = '', height = 0) => {
    const trimmed = typeof value === 'string' ? value.trim() : '';
    if (!trimmed || trimmed.length > 8192) return;
    if (reports >= 160 && limitations.has(localMediaLimitation)) return;
    let url; try { url = new URL(trimmed, document.baseURI); } catch { return; }
    emitParsed(url, source, type, height);
  };
  const sentSubtitles = new Set();
  const inferSubtitleLabel = pathname => {
    const slash = pathname.lastIndexOf('/');
    const file = slash >= 0 ? pathname.slice(slash + 1) : pathname;
    const stem = file.replace(subtitleUrlPath, '');
    if (!stem) return 'Subtitles';
    let decoded = stem;
    try { decoded = decodeURIComponent(stem); } catch {}
    const cleaned = decoded.replace(separatorChars, ' ').replace(controlChars, '').trim();
    return cleaned ? cleaned.slice(0, 128) : 'Subtitles';
  };
  const emitParsedSubtitle = (url, srclang = '', label = '', verifiedPath = false) => {
    if (sentSubtitles.size >= 32 || !isHttpProtocol(url.protocol)) return;
    if (!verifiedPath && !subtitleTrackPattern.test(url.pathname + url.search)) return;
    if (sentSubtitles.has(url.href)) return;
    sentSubtitles.add(url.href);
    window.webkit.messageHandlers.discovery.postMessage({
      scope,
      subtitle: {
        url: url.href,
        language: String(srclang || 'en').slice(0, 64),
        label: String(label || srclang || 'Subtitles').slice(0, 128)
      }
    });
  };
  const emitSubtitle = (value, srclang = '', label = '') => {
    const trimmed = typeof value === 'string' ? value.trim() : '';
    if (sentSubtitles.size >= 32 || !trimmed || trimmed.length > 8192) return;
    let url; try { url = new URL(trimmed, document.baseURI); } catch { return; }
    emitParsedSubtitle(url, srclang, label);
  };
  const isBudgetSaturated = () =>
    reports >= 160 && sentSubtitles.size >= 32 && limitations.has(localMediaLimitation);
  const scan = () => {
    if (reports < 160 || !limitations.has(localMediaLimitation)) {
      const nodes = document.querySelectorAll('video, audio, video source, audio source');
      const nodeLimit = Math.min(nodes.length, 500);
      for (let i = 0; i < nodeLimit; i++) {
        const node = nodes[i];
        if (node.srcObject) { reportLimitation(localMediaLimitation); continue; }
        if (reports >= 160 && limitations.has(localMediaLimitation)) break;
        const attrSrc = node.getAttribute('src');
        const src = node.currentSrc || (attrSrc && attrSrc.trim() ? (node.src || attrSrc) : '');
        if (src && src.trim()) emit(src, 'DOM media', node.type, node.videoHeight);
      }
    }
    if (sentSubtitles.size < 32) {
      const tracks = document.querySelectorAll('video track, audio track');
      const trackLimit = Math.min(tracks.length, 100);
      for (let i = 0; i < trackLimit; i++) {
        if (sentSubtitles.size >= 32) break;
        const track = tracks[i];
        const kind = (track.kind || '').toLowerCase();
        if (kind && kind !== 'subtitles' && kind !== 'captions') continue;
        const trackSrc = track.getAttribute('src') || track.src || '';
        if (trackSrc) emitSubtitle(trackSrc, track.srclang || track.getAttribute('srclang') || 'en', track.label || track.getAttribute('label') || 'Subtitles');
      }
    }
  };
  const hint = (url, type = '', source = 'Network hint') => {
    if (isBudgetSaturated()) return;
    const trimmed = typeof url === 'string' ? url.trim() : '';
    if (!trimmed || trimmed.length > 8192) return;
    let parsed; try { parsed = new URL(trimmed, document.baseURI); } catch { return; }
    const path = parsed.pathname;
    // A player fetches one segment after another, each with a video MIME type. They are pieces of a
    // stream the page already plays, not sources: reporting each would fill the report budget and
    // bury the playlist that matters. A browser-local blob still reports its limitation below.
    if (parsed.protocol !== 'blob:' && (segmentPath.test(path) || segmentMime.test(type))) return;
    if (mediaPath.test(path) || mediaMime.test(type)) {
      emitParsed(parsed, source, type);
      return;
    }
    if (subtitleUrlPath.test(path)) {
      emitParsedSubtitle(parsed, 'en', inferSubtitleLabel(path), true);
    }
  };
  const originalFetch = window.fetch;
  window.fetch = function(...args) {
    return originalFetch.apply(this, args).then(response => {
      // Discovery only observes. Whatever it does here, the page must still receive its own response.
      try {
        if (response && response.url && !(typeof response.status === 'number' && response.status >= 400)) {
          hint(response.url, response.headers?.get?.('content-type') || '', 'Fetch response hint');
        }
      } catch {}
      return response;
    });
  };
  const originalOpen = XMLHttpRequest.prototype.open;
  XMLHttpRequest.prototype.open = function(...args) {
    this.addEventListener('load', () => {
      if (this.responseURL && !(typeof this.status === 'number' && this.status >= 400)) {
        hint(this.responseURL, this.getResponseHeader('content-type') || '', 'XHR response hint');
      }
    }, {once: true});
    return originalOpen.apply(this, args);
  };
  let scheduled = false;
  let mutationQueued = false;
  const schedule = () => {
    if (scheduled || isBudgetSaturated()) return;
    scheduled = true;
    setTimeout(() => { scheduled = false; scan(); }, 100);
  };
  const scheduleMutation = () => {
    if (mutationQueued || scheduled || isBudgetSaturated()) return;
    mutationQueued = true;
    const flushMutation = () => {
      mutationQueued = false;
      schedule();
    };
    if (typeof queueMicrotask === 'function') {
      queueMicrotask(flushMutation);
    } else if (typeof requestAnimationFrame === 'function') {
      requestAnimationFrame(flushMutation);
    } else {
      flushMutation();
    }
  };
  new MutationObserver(scheduleMutation).observe(document, {subtree: true, childList: true, attributes: true, attributeFilter: ['src', 'type']});
  ['loadedmetadata', 'play', 'durationchange'].forEach(event => document.addEventListener(event, schedule, true));
  try { new PerformanceObserver(list => list.getEntries().slice(-100).forEach(entry => hint(entry.name, '', 'Resource timing hint'))).observe({type: 'resource', buffered: true}); } catch {}
  document.addEventListener('encrypted', () => reportLimitation('Encrypted media cannot be exported. Use the licensed player.'), true);
  const rescan = () => {
    // Native navigation reconciliation may have cleared UI messages. Replay the
    // bounded known limitations once, without reopening the event-flood path.
    limitations.forEach(limitation => window.webkit.messageHandlers.discovery.postMessage({scope, limitation}));
    sent.clear(); sentSubtitles.clear(); reports = 0; scan();
    performance.getEntriesByType('resource').slice(-100).forEach(entry => hint(entry.name, '', 'Resource timing hint'));
    for (let i = 0; i < Math.min(window.frames.length, 100); i++) {
      try { window.frames[i].postMessage('openscreen-rescan', '*'); } catch {}
    }
  };
  window.__openScreenDiscovery = {scope, rescan};
  window.addEventListener('message', event => { if (event.data === 'openscreen-rescan' && event.source === window.parent) rescan(); });
  window.addEventListener('pageshow', event => { if (event.persisted) rescan(); });
  document.addEventListener('DOMContentLoaded', scan, {once: true}); scan();
})();
