import { ReceiverBridge, isBridgeUrl } from './bridge.mjs';
import { commandForKey, commandForTileInteraction, shouldIgnoreKeyEvent } from './controls.mjs';
import { ReceiverPlayer } from './player.mjs';
import { WEB_RECEIVER_CAPABILITIES } from './protocol.mjs';
import { ReceiverSession } from './session.mjs';

const stageEl = document.getElementById('stage');
const primaryCardEl = document.getElementById('primary-card');
const primaryVideoEl = document.getElementById('primary-video');
const primaryCaptionEl = primaryCardEl.querySelector('figcaption');
const statusPhaseEl = document.getElementById('status-phase');
const statusTitleEl = document.getElementById('status-title');
const statusMessageEl = document.getElementById('status-message');
const multiviewHintEl = document.getElementById('multiview-hint');
const tileCards = new Map();
let lastStatus = null;

function setText(element, text) {
  if (element && element.textContent !== text) element.textContent = text;
}

/**
 * Cards are updated in place and never moved. Rebuilding or reparenting a `<video>` restarts or pauses it,
 * so the primary video keeps its own card and joins the grid through CSS.
 */
const view = {
  primaryVideo: primaryVideoEl,

  createTile(tile) {
    const card = document.createElement('figure');
    card.className = 'card';
    card.dataset.tileId = tile.id;
    const video = document.createElement('video');
    video.playsInline = true;
    const caption = document.createElement('figcaption');
    card.append(video, caption);
    stageEl.append(card);
    tileCards.set(tile.id, { card, caption });
    return video;
  },

  removeTile(id) {
    tileCards.get(id)?.card.remove();
    tileCards.delete(id);
  },

  showSubtitles(subtitles, selectedIndex) {
    for (const track of primaryVideoEl.querySelectorAll('track')) track.remove();
    for (const subtitle of subtitles) {
      const track = document.createElement('track');
      track.kind = 'subtitles';
      track.label = subtitle.label;
      track.srclang = subtitle.language;
      track.src = subtitle.url;
      primaryVideoEl.append(track);
    }
    view.selectSubtitle(selectedIndex);
  },

  selectSubtitle(selectedIndex) {
    // Only our own tracks: hls.js can add more to `video.textTracks`, which would shift the indices.
    [...primaryVideoEl.querySelectorAll('track')].forEach((element, index) => {
      element.track.mode = index === selectedIndex ? 'showing' : 'disabled';
    });
  },

  render(status, tiles) {
    lastStatus = status;
    const multiview = tiles.length > 0;
    setText(statusPhaseEl, status.phase);
    const phaseAttr = status.phase.toLowerCase();
    if (statusPhaseEl.dataset.phase !== phaseAttr) statusPhaseEl.dataset.phase = phaseAttr;
    setText(statusTitleEl, status.currentTitle ?? 'Ready for OpenScreen');
    setText(statusMessageEl, status.message ?? tiles.find((tile) => tile.message)?.message ?? '');
    stageEl.classList.toggle('grid', multiview && !status.expandedTileID);
    if (multiviewHintEl) multiviewHintEl.hidden = !multiview;
    primaryVideoEl.controls = !multiview;
    primaryCardEl.hidden = multiview && !tiles.some((tile) => tile.isPrimary);
    if (!multiview) {
      delete primaryCardEl.dataset.tileId;
      setText(primaryCaptionEl, '');
    }
    for (const tile of tiles) {
      const entry = tile.isPrimary ? { card: primaryCardEl, caption: primaryCaptionEl } : tileCards.get(tile.id);
      if (!entry) continue;
      if (tile.isPrimary && primaryCardEl.dataset.tileId !== tile.id) primaryCardEl.dataset.tileId = tile.id;
      entry.card.hidden = Boolean(status.expandedTileID) && status.expandedTileID !== tile.id;
      entry.card.classList.toggle('has-audio', tile.hasAudio);
      setText(entry.caption, `${tile.title}${tile.hasAudio ? ' (Audio)' : ''}`);
    }
  },
};

let bridge = null;
const player = new ReceiverPlayer(view, {
  onStatus: (status) => bridge?.publish(status),
  onAdvance: () => session.advanceRevision(),
});
const session = new ReceiverSession(player);

const wsUrl = new URLSearchParams(location.search).get('ws');
if (wsUrl && isBridgeUrl(wsUrl)) {
  bridge = new ReceiverBridge(wsUrl, {
    capabilities: WEB_RECEIVER_CAPABILITIES,
    execute: (command, controllerID, metadata) => session.execute(command, controllerID, metadata),
    getStatus: (controllerID) =>
      player.machine.snapshot({ redact: controllerID === null || controllerID !== session.ownerID }),
    onDisconnect: (controllerID) => session.controllerDisconnected(controllerID),
  });
  addEventListener('online', () => bridge.reconnectNow());
}

for (const type of ['pointerdown', 'keydown']) addEventListener(type, () => player.unblockSound());

for (const action of ['click', 'dblclick']) {
  stageEl.addEventListener(action, (event) => {
    const card = event.target?.closest?.('.card');
    const tileID = card?.dataset?.tileId;
    const command = commandForTileInteraction(tileID, lastStatus, action);
    if (command) session.executeLocal(command);
  });
}

addEventListener('keydown', (event) => {
  if (shouldIgnoreKeyEvent(event, lastStatus)) return;
  const command = commandForKey(event.key, lastStatus);
  if (!command) return;
  event.preventDefault();
  session.executeLocal(command);
});

setInterval(() => player.tick(), 1_000);

globalThis.__openscreenReceiver = {
  capabilities: WEB_RECEIVER_CAPABILITIES,
  dispatchCommand: (command) => session.executeLocal(command),
  getStatus: () => player.refresh(),
};

player.refresh();
// Last, because an `https:` page throws here when given a plain `ws:` address.
bridge?.connect();
