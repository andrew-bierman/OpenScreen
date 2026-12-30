import { ReceiverBridge, isBridgeUrl } from './bridge.mjs';
import { CaptionLoader, attachCaptionTrack } from './captions.mjs';
import { ReceiverPlayer } from './player.mjs';
import { WEB_RECEIVER_CAPABILITIES } from './protocol.mjs';
import { ReceiverSession } from './session.mjs';

const stageEl = document.getElementById('stage');
const primaryCardEl = document.getElementById('primary-card');
const primaryVideoEl = document.getElementById('primary-video');
const statusPhaseEl = document.getElementById('status-phase');
const statusTitleEl = document.getElementById('status-title');
const statusMessageEl = document.getElementById('status-message');
const tileCards = new Map();

function setText(element, text) {
  if (element.textContent !== text) element.textContent = text;
}

const captions = new CaptionLoader({
  attach: (vtt, subtitle) => attachCaptionTrack(primaryVideoEl, vtt, subtitle),
  onFailure: () => player.reportCaptionFailure(),
});

/**
 * Cards are updated in place and never moved. Rebuilding or reparenting a `<video>` restarts or pauses it,
 * so the primary video keeps its own card and joins the grid through CSS.
 */
const view = {
  primaryVideo: primaryVideoEl,

  createTile(tile) {
    const card = document.createElement('figure');
    card.className = 'card';
    const video = document.createElement('video');
    video.playsInline = true;
    const title = document.createElement('figcaption');
    card.append(video, title);
    stageEl.append(card);
    tileCards.set(tile.id, card);
    return video;
  },

  removeTile(id) {
    tileCards.get(id)?.remove();
    tileCards.delete(id);
  },

  showSubtitles(subtitles, selectedIndex) {
    captions.show(subtitles, selectedIndex);
  },

  selectSubtitle(selectedIndex) {
    captions.select(selectedIndex);
  },

  render(status, tiles) {
    const multiview = tiles.length > 0;
    setText(statusPhaseEl, status.phase);
    setText(statusTitleEl, status.currentTitle ?? 'Ready for OpenScreen');
    setText(statusMessageEl, status.message ?? tiles.find((tile) => tile.message)?.message ?? '');
    stageEl.classList.toggle('grid', multiview && !status.expandedTileID);
    primaryVideoEl.controls = !multiview;
    primaryCardEl.hidden = multiview && !tiles.some((tile) => tile.isPrimary);
    if (!multiview) setText(primaryCardEl.querySelector('figcaption'), '');
    for (const tile of tiles) {
      const card = tile.isPrimary ? primaryCardEl : tileCards.get(tile.id);
      card.hidden = Boolean(status.expandedTileID) && status.expandedTileID !== tile.id;
      card.classList.toggle('has-audio', tile.hasAudio);
      setText(card.querySelector('figcaption'), `${tile.title}${tile.hasAudio ? ' (Audio)' : ''}`);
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
setInterval(() => player.tick(), 1_000);

globalThis.__openscreenReceiver = {
  capabilities: WEB_RECEIVER_CAPABILITIES,
  dispatchCommand: (command) => session.executeLocal(command),
  getStatus: () => player.refresh(),
};

player.refresh();
// Last, because an `https:` page throws here when given a plain `ws:` address.
bridge?.connect();
