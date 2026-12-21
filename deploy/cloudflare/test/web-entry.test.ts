import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';

const REPO_ROOT = path.resolve(
  path.dirname(fileURLToPath(import.meta.url)),
  '..',
  '..',
  '..',
);
const INDEX_HTML = path.join(REPO_ROOT, 'web', 'index.html');
const CHANNEL_NAME = 'ssb_runner_instance_v1';
const LOCK_NAME = 'ssb_runner_instance_v1';

function coordinatorSource(): string {
  const html = fs.readFileSync(INDEX_HTML, 'utf8');
  const match = /<script id="ssb-single-instance">([\s\S]*?)<\/script>/.exec(
    html,
  );
  assert.ok(match, 'index.html must contain the single-instance coordinator');
  return match[1];
}

const COORDINATOR = coordinatorSource();

type Task = {
  id: number;
  time: number;
  interval: number | null;
  fn: (...args: any[]) => void;
  args: any[];
};

class FakeClock {
  now = 0;
  nextId = 1;
  tasks = new Map<number, Task>();

  setTimeout = (fn: (...args: any[]) => void, ms = 0, ...args: any[]) =>
    this.add(fn, ms, null, args);

  clearTimeout = (id: any) => {
    this.tasks.delete(Number(id));
  };

  setInterval = (fn: (...args: any[]) => void, ms = 0, ...args: any[]) =>
    this.add(fn, ms, Math.max(1, Number(ms) || 1), args);

  clearInterval = (id: any) => {
    this.tasks.delete(Number(id));
  };

  add(
    fn: (...args: any[]) => void,
    ms: number,
    interval: number | null,
    args: any[],
  ): number {
    const id = this.nextId++;
    this.tasks.set(id, {
      id,
      time: this.now + Math.max(0, Number(ms) || 0),
      interval,
      fn,
      args,
    });
    return id;
  }

  async flush(): Promise<void> {
    for (let i = 0; i < 40; i++) {
      await Promise.resolve();
    }
  }

  async advance(ms: number): Promise<void> {
    const target = this.now + Math.max(0, ms);
    await this.flush();
    for (;;) {
      let next: Task | null = null;
      for (const task of this.tasks.values()) {
        if (task.time > target) continue;
        if (
          !next ||
          task.time < next.time ||
          (task.time === next.time && task.id < next.id)
        ) {
          next = task;
        }
      }
      if (!next) break;
      this.now = next.time;
      if (next.interval === null) {
        this.tasks.delete(next.id);
      } else {
        next.time += next.interval;
      }
      next.fn(...next.args);
      await this.flush();
    }
    this.now = target;
    await this.flush();
  }
}

class BrowserChannel {
  browser: Browser;
  owner: Page | null;
  name: string;
  onmessage: ((event: { data: any }) => void) | null = null;
  closed = false;

  constructor(browser: Browser, owner: Page | null, name: string) {
    this.browser = browser;
    this.owner = owner;
    this.name = String(name);
    this.browser.registerChannel(this);
  }

  postMessage(data: any): void {
    if (!this.closed) this.browser.broadcast(this, data);
  }

  close(): void {
    this.closed = true;
    this.browser.unregisterChannel(this);
  }
}

class FakeLocks {
  holder: Page | 'external' | null = null;
  queue: Array<{
    owner: Page;
    cb: (lock: any) => any;
    resolve: (value: any) => void;
    reject: (error: any) => void;
    aborted: boolean;
  }> = [];

  holdExternal(): void {
    this.holder = 'external';
  }

  releaseExternal(): void {
    if (this.holder === 'external') {
      this.holder = null;
      this.grantNext();
    }
  }

  releasePage(page: Page): void {
    if (this.holder === page) {
      this.holder = null;
      this.grantNext();
    }
  }

  request(
    owner: Page,
    name: string,
    options: any,
    callback: (lock: any) => any,
  ): Promise<any> {
    return new Promise((resolve, reject) => {
      if (name !== LOCK_NAME) {
        resolve(callback(null));
        return;
      }
      const request = {
        owner,
        cb: callback,
        resolve,
        reject,
        aborted: false,
      };
      const signal = options?.signal;
      if (signal) {
        if (signal.aborted) {
          const error = new Error('aborted');
          error.name = 'AbortError';
          reject(error);
          return;
        }
        signal.addEventListener(
          'abort',
          () => {
            request.aborted = true;
            const error = new Error('aborted');
            error.name = 'AbortError';
            reject(error);
          },
          { once: true },
        );
      }
      if (options?.ifAvailable) {
        if (this.holder) {
          queueMicrotask(() => resolve(callback(null)));
          return;
        }
        this.startHolder(request);
        return;
      }
      this.queue.push(request);
      if (!this.holder) this.grantNext();
    });
  }

  grantNext(): void {
    while (this.queue.length) {
      const request = this.queue.shift();
      if (!request || request.aborted) continue;
      this.startHolder(request);
      return;
    }
  }

  startHolder(request: {
    owner: Page;
    cb: (lock: any) => any;
    resolve: (value: any) => void;
    reject: (error: any) => void;
    aborted: boolean;
  }): void {
    this.holder = request.owner;
    let result: any;
    try {
      result = request.cb({ name: LOCK_NAME, mode: 'exclusive' });
    } catch (error) {
      this.holder = null;
      request.reject(error);
      this.grantNext();
      return;
    }
    const release = () => {
      if (this.holder !== request.owner) return;
      this.holder = null;
      queueMicrotask(() => this.grantNext());
    };
    if (result && typeof result.then === 'function') {
      Promise.resolve(result).then(
        (value) => {
          request.resolve(value);
          release();
        },
        (error) => {
          request.reject(error);
          release();
        },
      );
    } else {
      request.resolve(result);
      release();
    }
  }
}

class FakeElement {
  id: string;
  textContent = '';
  hidden = false;
  disabled = false;
  onclick: (() => void) | null = null;
  title = '';
  style: Record<string, string> = {};
  attributes = new Map<string, string>();
  children: FakeElement[] = [];
  parentNode: FakeElement | null = null;
  classes = new Set<string>();
  classList = {
    add: (...names: string[]) => {
      for (const name of names) this.classes.add(name);
    },
    remove: (...names: string[]) => {
      for (const name of names) this.classes.delete(name);
    },
    toggle: (name: string, force?: boolean) => {
      const next = force === undefined ? !this.classes.has(name) : !!force;
      if (next) this.classes.add(name);
      else this.classes.delete(name);
      return next;
    },
    contains: (name: string) => this.classes.has(name),
  };

  constructor(id = '') {
    this.id = id;
  }

  setAttribute(name: string, value: string): void {
    this.attributes.set(name, String(value));
  }

  removeAttribute(name: string): void {
    this.attributes.delete(name);
  }

  appendChild(child: FakeElement): FakeElement {
    this.children.push(child);
    child.parentNode = this;
    return child;
  }

  removeChild(child: FakeElement): FakeElement {
    this.children = this.children.filter((item) => item !== child);
    child.parentNode = null;
    return child;
  }

  select(): void {}

  getContext(): null {
    return null;
  }
}

const WAIT_IDS = [
  'ssb-wait',
  'ssb-stage',
  'ssb-bar',
  'ssb-actions',
  'ssb-wait-title',
  'ssb-wait-body',
  'ssb-wait-note',
  'ssb-wait-hint',
  'ssb-wait-primary',
  'ssb-wait-secondary',
  'ssb-wait-copy',
];

class Page {
  browser: Browser;
  url: URL;
  sandbox: Record<string, any> = {};
  elements = new Map<string, FakeElement>();
  copied: string[] = [];
  reloads = 0;
  bootCalls = 0;
  launchConsumer: ((params: any) => void) | null = null;
  host: any;
  body = new FakeElement('body');

  constructor(
    browser: Browser,
    url: string,
    options: { launchQueue?: boolean } = {},
  ) {
    this.browser = browser;
    this.url = new URL(url);
    for (const id of WAIT_IDS) {
      this.elements.set(id, new FakeElement(id));
    }
    this.install(options);
  }

  element(id: string): FakeElement {
    const node = this.elements.get(id);
    assert.ok(node, `missing element #${id}`);
    return node;
  }

  async advance(ms: number): Promise<void> {
    await this.browser.clock.advance(ms);
  }

  start(): void {
    this.host.start();
  }

  attach(handlers: {
    shutdown?: () => any;
    offerChallenge?: (raw: string) => any;
    offerShare?: (raw: string) => any;
  }): void {
    this.host.attach(
      handlers.shutdown,
      handlers.offerChallenge,
      handlers.offerShare,
    );
  }

  install(options: { launchQueue?: boolean }): void {
    const page = this;
    const sandbox = this.sandbox;
    const document = {
      title: 'SSB Runner',
      visibilityState: 'visible',
      hidden: false,
      body: this.body,
      getElementById(id: string): FakeElement | null {
        return page.elements.get(id) || null;
      },
      createElement(): FakeElement {
        return new FakeElement();
      },
      querySelector(): null {
        return null;
      },
      addEventListener(): void {},
      removeEventListener(): void {},
      hasFocus(): boolean {
        return true;
      },
    };
    const location = {
      get href(): string {
        return page.url.href;
      },
      get origin(): string {
        return page.url.origin;
      },
      reload(): void {
        page.reloads++;
      },
    };
    const history = {
      replaceState(_data: any, _title: string, next: string): void {
        page.url = new URL(String(next), page.url.href);
      },
    };
    const navigator = {
      locks: {
        request: (name: string, opts: any, cb: (lock: any) => any) =>
          page.browser.locks.request(page, name, opts, cb),
      },
      clipboard: {
        writeText(text: string): Promise<void> {
          page.copied.push(String(text));
          return Promise.resolve();
        },
      },
      platform: 'MacIntel',
    };
    const launchQueue =
      options.launchQueue === false
        ? undefined
        : {
            setConsumer(fn: (params: any) => void): void {
              page.launchConsumer = fn;
            },
          };
    const ssb: Record<string, any> = {
      strings: new Proxy(
        {},
        {
          get: (_target, key) => (typeof key === 'string' ? `__${key}__` : ''),
        },
      ),
      bootApp(): void {
        page.bootCalls++;
      },
    };
    const clock = this.browser.clock;
    Object.assign(sandbox, {
      __ssb: ssb,
      document,
      location,
      history,
      navigator,
      URL,
      AbortController,
      console: { log() {}, warn() {}, error() {} },
      setTimeout: clock.setTimeout,
      clearTimeout: clock.clearTimeout,
      setInterval: clock.setInterval,
      clearInterval: clock.clearInterval,
      queueMicrotask,
      focus(): void {},
      addEventListener(): void {},
      removeEventListener(): void {},
    });
    if (launchQueue) sandbox.launchQueue = launchQueue;
    sandbox.window = sandbox;
    sandbox.globalThis = sandbox;
    sandbox.BroadcastChannel = function BoundBroadcastChannel(name: string) {
      return new BrowserChannel(page.browser, page, name);
    };
    sandbox.structuredClone = structuredClone;
    vm.createContext(sandbox);
    vm.runInContext(COORDINATOR, sandbox, {
      filename: 'web/index.html#ssb-single-instance',
    });
    this.host = sandbox.__ssb.singleInstance;
  }
}

class Browser {
  clock = new FakeClock();
  locks = new FakeLocks();
  channels = new Map<string, Set<BrowserChannel>>();

  registerChannel(channel: BrowserChannel): void {
    let set = this.channels.get(channel.name);
    if (!set) {
      set = new Set();
      this.channels.set(channel.name, set);
    }
    set.add(channel);
  }

  unregisterChannel(channel: BrowserChannel): void {
    this.channels.get(channel.name)?.delete(channel);
  }

  broadcast(sender: BrowserChannel, data: any): void {
    const targets = Array.from(this.channels.get(sender.name) || []);
    for (const target of targets) {
      if (target === sender || target.closed) continue;
      queueMicrotask(() => {
        if (target.closed || typeof target.onmessage !== 'function') return;
        target.onmessage({ data: structuredClone(data) });
      });
    }
  }

  openPage(url: string, options: { launchQueue?: boolean } = {}): Page {
    return new Page(this, url, options);
  }

  openPeer(name = CHANNEL_NAME): BrowserChannel {
    return new BrowserChannel(this, null, name);
  }

  async flush(): Promise<void> {
    await this.clock.flush();
  }
}

async function startRunning(page: Page): Promise<void> {
  page.start();
  await page.advance(700);
  await page.advance(0);
  page.host.setState('idle');
}

async function startWaiting(page: Page): Promise<void> {
  page.start();
  await page.advance(700);
  await page.advance(0);
}

test('captures #share= until confirm and keeps conflicts untouched', async () => {
  const browser = new Browser();
  const original =
    'https://s.ssbrunner.com/?lang=en#keep=1&share=NEWTOKEN&extra=2';
  const page = browser.openPage(original);
  await startRunning(page);
  assert.equal(page.bootCalls, 1);
  assert.equal(page.url.href, original, 'boot must not rewrite the URL');
  assert.equal(page.host.entryConflict(), false);
  assert.equal(page.host.takeShareFragment(), 'NEWTOKEN');
  assert.equal(page.host.takeShareFragment(), null, 'the fragment is one-shot');
  page.host.confirmShareFragment();
  assert.equal(page.url.search, '?lang=en');
  assert.equal(page.url.hash, '#keep=1&extra=2');
  page.host.confirmShareFragment();
  assert.equal(page.url.hash, '#keep=1&extra=2');

  for (const conflictUrl of [
    'https://s.ssbrunner.com/?challenge=old#share=NEWTOKEN',
    'https://s.ssbrunner.com/#share=one&share=two',
  ]) {
    const conflict = browser.openPage(conflictUrl);
    await startRunning(conflict);
    assert.equal(conflict.host.entryConflict(), true);
    assert.equal(conflict.host.takeShareFragment(), null);
    conflict.host.confirmShareFragment();
    assert.equal(conflict.url.href, conflictUrl);
  }
});

test('hands a new share to a capable running tab and clears only share', async () => {
  const browser = new Browser();
  const running = browser.openPage('https://s.ssbrunner.com/');
  await startRunning(running);
  const received: string[] = [];
  running.attach({
    shutdown: () => undefined,
    offerChallenge: () => false,
    offerShare: (raw) => {
      received.push(raw);
      return true;
    },
  });

  const waiting = browser.openPage(
    'https://s.ssbrunner.com/?tab=2#share=NEWTOKEN&keep=1',
  );
  await startWaiting(waiting);
  assert.equal(waiting.bootCalls, 0);
  assert.equal(
    waiting.element('ssb-wait-primary').textContent,
    '__shareLocate__',
  );
  assert.equal(waiting.element('ssb-wait-primary').disabled, false);
  assert.equal(waiting.element('ssb-wait-primary').hidden, false);
  assert.equal(waiting.element('ssb-wait-copy').textContent, '__copyLink__');
  assert.equal(waiting.element('ssb-wait-copy').hidden, false);

  waiting.element('ssb-wait-primary').onclick?.();
  await browser.flush();
  assert.deepEqual(received, ['NEWTOKEN']);
  assert.equal(waiting.element('ssb-wait-note').textContent, '__shareSent__');
  assert.equal(waiting.element('ssb-wait-copy').hidden, true);
  assert.equal(waiting.element('ssb-wait-primary').textContent, '__locate__');
  assert.equal(waiting.url.search, '?tab=2');
  assert.equal(waiting.url.hash, '#keep=1');
  assert.equal(waiting.url.href.includes('share='), false);
});

test('deduplicates an import ID in flight and after acceptance', async () => {
  const browser = new Browser();
  const running = browser.openPage('https://s.ssbrunner.com/');
  await startRunning(running);
  const peer = browser.openPeer();
  const replies: Array<{ importId: string; accepted: boolean }> = [];
  let runningId = '';
  peer.onmessage = (event) => {
    const data = event.data;
    if (data.type === 'status') runningId = data.from;
    if (data.type === 'share-result') replies.push(data);
  };
  peer.postMessage({ type: 'discover', from: 'peer-waiter' });
  await browser.flush();
  assert.ok(runningId);

  let calls = 0;
  let resolveFirst: ((value: boolean) => void) | null = null;
  running.attach({
    shutdown: () => undefined,
    offerChallenge: () => false,
    offerShare: () => {
      calls++;
      return new Promise<boolean>((resolve) => {
        resolveFirst = resolve;
      });
    },
  });
  const offer = (importId: string) =>
    peer.postMessage({
      type: 'share-offer',
      from: 'peer-waiter',
      to: runningId,
      importId,
      marker: 'share',
      payload: 'NEWTOKEN',
    });
  offer('s1');
  offer('s1');
  await browser.flush();
  assert.equal(calls, 1);
  assert.equal(replies.length, 0);
  resolveFirst?.(true);
  await browser.flush();
  assert.equal(replies.length, 2);
  assert.ok(replies.every((item) => item.importId === 's1' && item.accepted));
  offer('s1');
  await browser.flush();
  assert.equal(calls, 1, 'accepted import IDs return the cached result');
  assert.equal(replies.length, 3);
  assert.equal(replies[2].accepted, true);

  offer('toString');
  await browser.flush();
  assert.equal(calls, 2, 'prototype keys are not accepted IDs');
  resolveFirst?.(false);
  await browser.flush();
  assert.equal(replies[3].importId, 'toString');
  assert.equal(replies[3].accepted, false);
});

test('times out, rejects and retries with the same import ID', async () => {
  const browser = new Browser();
  browser.locks.holdExternal();
  const peer = browser.openPeer();
  let waitingId = '';
  const sent: any[] = [];
  peer.onmessage = (event) => {
    const data = event.data;
    if (data.type === 'discover') {
      waitingId = data.from;
      peer.postMessage({
        type: 'status',
        from: 'peer-running',
        to: waitingId,
        state: 'idle',
        booted: true,
        sharePreview: true,
      });
      return;
    }
    if (data.type === 'share-offer') sent.push(data);
  };
  const waiting = browser.openPage(
    'https://s.ssbrunner.com/?tab=3#share=NEWTOKEN&keep=1',
  );
  await startWaiting(waiting);
  assert.equal(waitingId.length > 0, true);
  assert.equal(
    waiting.element('ssb-wait-primary').textContent,
    '__shareLocate__',
  );
  assert.equal(waiting.element('ssb-wait-primary').disabled, false);

  waiting.element('ssb-wait-primary').onclick?.();
  await browser.flush();
  assert.equal(sent.length, 1);
  assert.equal(sent[0].marker, 'share');
  assert.equal(sent[0].payload, 'NEWTOKEN');
  assert.equal(sent[0].to, 'peer-running');
  assert.equal(typeof sent[0].importId, 'string');
  assert.ok(sent[0].importId.length > 0);
  const importId = sent[0].importId;

  // A foreign sender or import ID cannot clear the source link.
  peer.postMessage({
    type: 'share-result',
    from: 'someone-else',
    to: waitingId,
    importId,
    accepted: true,
  });
  peer.postMessage({
    type: 'share-result',
    from: 'peer-running',
    to: waitingId,
    importId: 'other',
    accepted: true,
  });
  await browser.flush();
  assert.equal(waiting.url.hash, '#share=NEWTOKEN&keep=1');

  await waiting.advance(5000);
  assert.equal(
    waiting.element('ssb-wait-note').textContent,
    '__shareTimeout__',
  );
  assert.equal(waiting.url.hash, '#share=NEWTOKEN&keep=1');
  assert.equal(
    sent.some((message) => message.type === 'takeover-request'),
    false,
    'a timeout never starts a takeover',
  );

  waiting.element('ssb-wait-primary').onclick?.();
  await browser.flush();
  assert.equal(sent.length, 2);
  assert.equal(sent[1].importId, importId, 'retry keeps the import ID');
  peer.postMessage({
    type: 'share-result',
    from: 'peer-running',
    to: waitingId,
    importId,
    accepted: false,
  });
  await browser.flush();
  assert.equal(
    waiting.element('ssb-wait-note').textContent,
    '__shareRejected__',
  );
  assert.equal(waiting.element('ssb-wait-copy').hidden, false);
  assert.equal(waiting.url.hash, '#share=NEWTOKEN&keep=1');

  waiting.element('ssb-wait-primary').onclick?.();
  await browser.flush();
  assert.equal(sent.length, 3);
  assert.equal(sent[2].importId, importId);
  peer.postMessage({
    type: 'share-result',
    from: 'peer-running',
    to: waitingId,
    importId,
    accepted: true,
  });
  await browser.flush();
  assert.equal(waiting.element('ssb-wait-note').textContent, '__shareSent__');
  assert.equal(waiting.url.search, '?tab=3');
  assert.equal(waiting.url.hash, '#keep=1');
});

test('refuses a new share against a tab without preview capability', async () => {
  const browser = new Browser();
  const running = browser.openPage('https://s.ssbrunner.com/');
  await startRunning(running);
  running.attach({
    shutdown: () => undefined,
    offerChallenge: () => true,
  });
  const waiting = browser.openPage('https://s.ssbrunner.com/#share=NEWTOKEN');
  await startWaiting(waiting);
  const primary = waiting.element('ssb-wait-primary');
  assert.equal(primary.textContent, '__shareLocate__');
  assert.equal(primary.disabled, true);
  assert.equal(
    waiting.element('ssb-wait-note').textContent,
    '__shareUnsupported__',
  );
  assert.equal(waiting.element('ssb-wait-copy').hidden, false);
  assert.equal(
    waiting.element('ssb-wait-secondary').textContent,
    '__takeover__',
  );
  assert.equal(waiting.element('ssb-wait-secondary').disabled, false);

  const received: string[] = [];
  running.attach({
    shutdown: () => undefined,
    offerChallenge: () => true,
    offerShare: (raw) => {
      received.push(raw);
      return true;
    },
  });
  await browser.flush();
  assert.equal(primary.disabled, false);
  assert.equal(waiting.element('ssb-wait-note').textContent, '');
  primary.onclick?.();
  await browser.flush();
  assert.deepEqual(received, ['NEWTOKEN']);
  assert.equal(waiting.url.hash, '');
});

test('still forwards legacy challenge-offer only as a preview request', async () => {
  const browser = new Browser();
  const running = browser.openPage('https://s.ssbrunner.com/');
  await startRunning(running);
  const legacyCalls: string[] = [];
  const shareCalls: string[] = [];
  running.attach({
    shutdown: () => undefined,
    offerChallenge: (raw) => {
      legacyCalls.push(raw);
      return true;
    },
    offerShare: (raw) => {
      shareCalls.push(raw);
      return true;
    },
  });
  const waiting = browser.openPage(
    'https://s.ssbrunner.com/?tab=4&challenge=legacy-value',
  );
  await startWaiting(waiting);
  assert.equal(
    waiting.element('ssb-wait-primary').textContent,
    '__challengeLocate__',
  );
  waiting.element('ssb-wait-primary').onclick?.();
  await browser.flush();
  assert.deepEqual(legacyCalls, ['legacy-value']);
  assert.deepEqual(shareCalls, []);
  assert.equal(waiting.url.search, '?tab=4');
  assert.equal(
    waiting.element('ssb-wait-note').textContent,
    '__challengeSent__',
  );
});

test('offers a same-origin running launch once and cleans only accepted share', async () => {
  const browser = new Browser();
  const running = browser.openPage('https://s.ssbrunner.com/');
  await startRunning(running);
  const received: string[] = [];
  running.attach({
    shutdown: () => undefined,
    offerChallenge: () => false,
    offerShare: (raw) => {
      received.push(raw);
      return true;
    },
  });
  running.sandbox.history.replaceState(
    null,
    '',
    'https://s.ssbrunner.com/#share=NEWTOKEN&keep=1',
  );
  const target = 'https://s.ssbrunner.com/#share=NEWTOKEN&keep=1';
  running.launchConsumer?.({ targetURL: target });
  await browser.flush();
  assert.deepEqual(received, ['NEWTOKEN']);
  assert.equal(running.url.href, 'https://s.ssbrunner.com/#keep=1');
  await browser.flush();
  running.launchConsumer?.({ targetURL: target });
  await browser.flush();
  assert.deepEqual(received, ['NEWTOKEN']);
  running.launchConsumer?.({
    targetURL: 'https://evil.example/#share=OLD',
  });
  await browser.flush();
  assert.deepEqual(received, ['NEWTOKEN']);
});

test('restores a same-origin PWA share fragment when waiting becomes running', async () => {
  const browser = new Browser();
  const running = browser.openPage('https://s.ssbrunner.com/');
  await startRunning(running);
  running.attach({
    shutdown: () => undefined,
    offerChallenge: () => true,
    offerShare: () => true,
  });
  const waiting = browser.openPage('https://s.ssbrunner.com/?foo=1');
  await startWaiting(waiting);
  assert.ok(waiting.launchConsumer);

  waiting.launchConsumer?.({
    targetURL: 'https://evil.example/#share=NEWTOKEN',
  });
  await browser.flush();
  assert.equal(waiting.element('ssb-wait-copy').hidden, true);
  assert.equal(waiting.host.takeShareFragment(), null);

  waiting.launchConsumer?.({
    targetURL: 'https://s.ssbrunner.com/?challenge=old#share=NEWTOKEN',
  });
  await browser.flush();
  assert.equal(waiting.element('ssb-wait-copy').hidden, true);
  assert.equal(waiting.host.takeShareFragment(), null);

  waiting.launchConsumer?.({
    targetURL: 'https://s.ssbrunner.com/#share=NEWTOKEN&keep=1',
  });
  await browser.flush();
  assert.equal(waiting.element('ssb-wait-copy').hidden, false);
  assert.equal(waiting.url.search, '?foo=1', 'launch target stays off the URL');

  browser.locks.releasePage(running);
  await waiting.advance(2000);
  assert.equal(waiting.bootCalls, 1);
  assert.equal(waiting.url.search, '?foo=1');
  assert.equal(waiting.url.hash, '#share=NEWTOKEN&keep=1');
  assert.equal(waiting.url.href.includes('?challenge='), false);
  assert.equal(waiting.host.takeShareFragment(), 'NEWTOKEN');
  waiting.host.confirmShareFragment();
  assert.equal(waiting.url.href, 'https://s.ssbrunner.com/?foo=1#keep=1');
});
