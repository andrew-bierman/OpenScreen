import {
  RECEIVER_PHASES,
  ReceiverStateMachine,
  WEB_RECEIVER_CAPABILITIES,
  validateCommand,
} from './protocol.mjs';

const videoEl = document.getElementById('primary-video');
const statusPhaseEl = document.getElementById('status-phase');
const statusTitleEl = document.getElementById('status-title');
const multiviewGridEl = document.getElementById('multiview-grid');
const tilePlayers = new Map();
let primaryHls = null;

function attachMedia(video, url) {
  if (globalThis.Hls && globalThis.Hls.isSupported() && url.includes('.m3u8')) {
    const hls = new globalThis.Hls({ enableWorker: true });
    hls.loadSource(url);
    hls.attachMedia(video);
    return hls;
  }
  video.src = url;
  return null;
}

function clearPrimaryHls() {
  if (primaryHls) {
    primaryHls.destroy();
    primaryHls = null;
  }
}

function syncSubtitles(item) {
  for (const track of [...videoEl.querySelectorAll('track')]) {
    track.remove();
  }
  for (const [index, sub] of (item?.subtitles ?? []).entries()) {
    const track = document.createElement('track');
    track.kind = 'subtitles';
    track.label = sub.label;
    track.srclang = sub.language;
    track.src = sub.url;
    if (index === stateMachine.selectedSubtitle) track.default = true;
    videoEl.appendChild(track);
  }
}

function renderMultiview(status) {
  multiviewGridEl.innerHTML = '';
  if (!status.tiles || status.tiles.length === 0) {
    for (const entry of tilePlayers.values()) {
      entry.hls?.destroy();
    }
    tilePlayers.clear();
    multiviewGridEl.hidden = true;
    videoEl.hidden = false;
    return;
  }

  videoEl.hidden = true;
  multiviewGridEl.hidden = false;
  for (const tile of status.tiles) {
    const card = document.createElement('div');
    card.className = 'tile';
    if (status.expandedTileID === tile.id) card.classList.add('expanded');
    const title = document.createElement('div');
    title.className = 'tile-title';
    title.textContent = `${tile.title}${tile.hasAudio ? ' (Audio)' : ''}`;
    const tileVideo = document.createElement('video');
    tileVideo.autoplay = true;
    tileVideo.playsInline = true;
    tileVideo.muted = !tile.hasAudio;
    const hls = attachMedia(tileVideo, tile.url ?? '');
    tilePlayers.set(tile.id, { hls, video: tileVideo });
    card.appendChild(tileVideo);
    card.appendChild(title);
    multiviewGridEl.appendChild(card);
  }
}

const stateMachine = new ReceiverStateMachine((event) => {
  switch (event.type) {
    case 'load':
      clearPrimaryHls();
      syncSubtitles(event.item);
      primaryHls = attachMedia(videoEl, event.item.url);
      videoEl.play().catch(() => {});
      break;
    case 'play':
      videoEl.play().catch(() => {});
      break;
    case 'pause':
      videoEl.pause();
      break;
    case 'seek':
      videoEl.currentTime = event.position;
      break;
    case 'stop':
      clearPrimaryHls();
      videoEl.removeAttribute('src');
      videoEl.load();
      break;
    case 'selectSubtitle':
      for (let i = 0; i < videoEl.textTracks.length; i += 1) {
        videoEl.textTracks[i].mode = i === event.index ? 'showing' : 'disabled';
      }
      break;
    default:
      break;
  }
});

function renderStatus(status) {
  statusPhaseEl.textContent = status.phase;
  statusTitleEl.textContent = status.currentTitle ?? 'Ready for OpenScreen';
  renderMultiview(status);
}

videoEl.addEventListener('playing', () => {
  stateMachine.phase = RECEIVER_PHASES.PLAYING;
  renderStatus(stateMachine.snapshot());
});

videoEl.addEventListener('pause', () => {
  if (stateMachine.currentItem) {
    stateMachine.phase = RECEIVER_PHASES.PAUSED;
    renderStatus(stateMachine.snapshot());
  }
});

videoEl.addEventListener('timeupdate', () => {
  stateMachine.position = Number.isFinite(videoEl.currentTime) ? videoEl.currentTime : 0;
  stateMachine.duration = Number.isFinite(videoEl.duration) && videoEl.duration > 0 ? videoEl.duration : null;
});

function dispatchCommand(command) {
  if (!validateCommand(command)) {
    throw new Error('Invalid ReceiverCommand');
  }
  const status = stateMachine.apply(command);
  renderStatus(status);
  return status;
}

const params = new URLSearchParams(globalThis.location?.search ?? '');
const wsUrl = params.get('ws');
if (wsUrl) {
  const socket = new WebSocket(wsUrl);
  socket.addEventListener('open', () => {
    socket.send(JSON.stringify({ capabilities: WEB_RECEIVER_CAPABILITIES, status: stateMachine.snapshot() }));
  });
  socket.addEventListener('message', (msg) => {
    try {
      const packet = JSON.parse(String(msg.data));
      if (packet.command) {
        const status = dispatchCommand(packet.command);
        socket.send(JSON.stringify({ status }));
      }
    } catch {
      // Ignore malformed bridge frames
    }
  });
}

globalThis.__openscreenReceiver = {
  capabilities: WEB_RECEIVER_CAPABILITIES,
  dispatchCommand,
  getStatus: () => stateMachine.snapshot(),
};

renderStatus(stateMachine.snapshot());
