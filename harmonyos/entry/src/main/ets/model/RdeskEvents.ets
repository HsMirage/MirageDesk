// MirageDesk event JSON model + in-process dispatcher.
// Event payloads mirror FlutterHandler::push_event exactly
// (docs/harmonyos-migration/ohos-controller-ffi.md §3): every event carries a
// "name" field; other values are strings, null, or nested JSON strings.

import { evStr, evNum, evBool } from './Utils';

export class RdeskEvent {
  name: string = '';
  values: Record<string, string> = {};
  keys: string[] = [];

  get(key: string): string {
    const v = this.values[key];
    return v !== undefined ? v : '';
  }

  num(key: string): number {
    return evNum(this.get(key));
  }

  bool(key: string): boolean {
    return evBool(this.get(key));
  }
}

export function parseEvent(json: string): RdeskEvent {
  const ev = new RdeskEvent();
  try {
    const obj: Object = JSON.parse(json) as Object;
    const rec: Record<string, Object> = obj as Record<string, Object>;
    const ks: string[] = Object.keys(rec);
    for (const k of ks) {
      const v = rec[k];
      if (k === 'name') {
        ev.name = evStr(v);
      } else if (v !== undefined && v !== null) {
        ev.values[k] = evStr(v);
        ev.keys.push(k);
      }
    }
  } catch (e) {
    ev.name = '';
  }
  return ev;
}

export type EventHandler = (ev: RdeskEvent) => void;
export type ClipboardHandler = (text: string) => void;

class EventDispatcher {
  private handlers: EventHandler[] = [];
  private sessionHandlers: Map<string, EventHandler[]> = new Map();
  private pendingBySid: Map<string, RdeskEvent[]> = new Map();
  private clipboardHandlers: ClipboardHandler[] = [];
  // Contents last written to the system pasteboard on behalf of a remote
  // peer. The pasteboard 'update' watchers compare against it so the echo of
  // our own write is not pushed back to the peer.
  lastRemoteClipboard: string = '';

  subscribe(handler: EventHandler): void {
    this.handlers.push(handler);
  }

  unsubscribe(handler: EventHandler): void {
    const i = this.handlers.indexOf(handler);
    if (i >= 0) {
      this.handlers.splice(i, 1);
    }
  }

  // Subscribe a page to a specific session ID and replay any events that
  // arrived between ffiProtoConnect/ffiSessionStart and aboutToAppear.
  subscribeSession(sid: string, handler: EventHandler): void {
    if (sid.length === 0) {
      this.subscribe(handler);
      return;
    }
    let list = this.sessionHandlers.get(sid);
    if (list === undefined) {
      list = [];
      this.sessionHandlers.set(sid, list);
    }
    list.push(handler);
    const queued = this.pendingBySid.get(sid);
    if (queued !== undefined) {
      this.pendingBySid.delete(sid);
      for (const ev of queued) {
        try {
          handler(ev);
        } catch (e) {
          console.error(`miragedesk buffered event handler failed: ${e}`);
        }
      }
    }
  }

  unsubscribeSession(sid: string, handler: EventHandler): void {
    if (sid.length === 0) {
      this.unsubscribe(handler);
      return;
    }
    const list = this.sessionHandlers.get(sid);
    if (list !== undefined) {
      const i = list.indexOf(handler);
      if (i >= 0) {
        list.splice(i, 1);
      }
      if (list.length === 0) {
        this.sessionHandlers.delete(sid);
      }
    }
    this.pendingBySid.delete(sid);
  }

  dispatch(ev: RdeskEvent): void {
    for (const h of this.handlers) {
      try {
        h(ev);
      } catch (e) {
        console.error(`miragedesk event handler failed: ${e}`);
      }
    }
    const sid = ev.get('sid');
    if (sid.length === 0) {
      return;
    }
    const list = this.sessionHandlers.get(sid);
    if (list !== undefined && list.length > 0) {
      for (const h of list) {
        try {
          h(ev);
        } catch (e) {
          console.error(`miragedesk session event handler failed: ${e}`);
        }
      }
      return;
    }
    // Buffer early session events (fast connect errors / ssh_ready / peer_info)
    // until the target page mounts and calls subscribeSession.
    let buf = this.pendingBySid.get(sid);
    if (buf === undefined) {
      if (this.pendingBySid.size >= 8) {
        const firstKey = this.pendingBySid.keys().next().value as string | undefined;
        if (firstKey !== undefined) {
          this.pendingBySid.delete(firstKey);
        }
      }
      buf = [];
      this.pendingBySid.set(sid, buf);
    }
    if (buf.length < 64) {
      buf.push(ev);
    }
  }

  subscribeClipboard(handler: ClipboardHandler): void {
    this.clipboardHandlers.push(handler);
  }

  unsubscribeClipboard(handler: ClipboardHandler): void {
    const i = this.clipboardHandlers.indexOf(handler);
    if (i >= 0) {
      this.clipboardHandlers.splice(i, 1);
    }
  }

  dispatchClipboard(text: string): void {
    this.lastRemoteClipboard = text;
    for (const h of this.clipboardHandlers) {
      try {
        h(text);
      } catch (e) {
        console.error(`miragedesk clipboard handler failed: ${e}`);
      }
    }
  }
}

// Native callbacks are registered once in EntryAbility and fanned out to the
// active page through this singleton.
export const globalEvents: EventDispatcher = new EventDispatcher();
