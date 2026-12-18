import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';

// The support gate lives inline in web/index.html so it can run synchronously
// before the preload scanner fetches any asset. These tests load that exact
// script into a vm sandbox and exercise the device matrix from
// docs/design/web_phone_unsupported_design.md §3.5 and §7.1.

const ROOT = path.resolve(
  path.dirname(fileURLToPath(import.meta.url)),
  '../../..',
);
const INDEX_PATH = path.join(ROOT, 'web', 'index.html');

function readIndex(): string {
  return fs.readFileSync(INDEX_PATH, 'utf8');
}

function loadGateScript(): string {
  const match = readIndex().match(
    /<script id="ssb-support-gate">([\s\S]*?)<\/script>/,
  );
  assert.ok(match, 'web/index.html must contain the ssb-support-gate script');
  return match[1];
}

interface GateEnv {
  userAgent?: string;
  userAgentData?: Record<string, unknown> | null;
  platform?: string;
  maxTouchPoints?: number;
  screen?: { width: number; height: number };
  media?: Record<string, boolean>;
}

interface RunOptions {
  language?: string;
  preloads?: Array<Record<string, string>>;
}

function runGate(env: GateEnv, options: RunOptions = {}) {
  const links: Array<Record<string, any>> = [];
  const document = {
    head: {
      appendChild(node: Record<string, any>) {
        links.push(node);
      },
    },
    createElement() {
      return {
        attributes: {} as Record<string, string>,
        setAttribute(name: string, value: string) {
          this.attributes[name] = value;
        },
      } as Record<string, any>;
    },
  };

  const language = options.language ?? 'en';
  const navigator = {
    userAgent: env.userAgent ?? '',
    userAgentData: env.userAgentData ?? null,
    platform: env.platform ?? '',
    maxTouchPoints: env.maxTouchPoints ?? 0,
    language,
    languages: [language],
  };
  const screen = env.screen ?? { width: 0, height: 0 };
  const media = env.media ?? {};

  const sandbox: Record<string, any> = {
    navigator,
    screen,
    document,
    console,
    matchMedia(query: string) {
      return { matches: !!media[query] };
    },
  };
  sandbox.window = sandbox;
  if (options.preloads) {
    sandbox.__ssbPreloads = options.preloads;
  }

  vm.createContext(sandbox);
  vm.runInContext(loadGateScript(), sandbox, {
    filename: 'ssb-support-gate.js',
  });
  return { sandbox, links };
}

function resultFor(env: GateEnv) {
  return runGate(env).sandbox.__ssb.gateResult as {
    supported: boolean;
    reason: string | null;
  };
}

const FINE = '(any-pointer: fine)';
const COARSE = '(hover: none) and (pointer: coarse)';

const UA = {
  iphoneSafari:
    'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) ' +
    'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 ' +
    'Mobile/15E148 Safari/604.1',
  iphoneCrios:
    'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) ' +
    'AppleWebKit/605.1.15 (KHTML, like Gecko) CriOS/120.0.6099.119 ' +
    'Mobile/15E148 Safari/604.1',
  iphoneWeChat:
    'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) ' +
    'AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148 ' +
    'MicroMessenger/8.0.47(0x18002f2c) NetType/WIFI Language/zh_CN',
  ipadSafari:
    'Mozilla/5.0 (iPad; CPU OS 17_0 like Mac OS X) ' +
    'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 ' +
    'Mobile/15E148 Safari/604.1',
  ipadCrios:
    'Mozilla/5.0 (iPad; CPU OS 17_0 like Mac OS X) ' +
    'AppleWebKit/605.1.15 (KHTML, like Gecko) CriOS/120.0.6099.119 ' +
    'Mobile/15E148 Safari/604.1',
  macSafari:
    'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) ' +
    'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15',
  macChrome:
    'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) ' +
    'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
  androidPhone:
    'Mozilla/5.0 (Linux; Android 14; Pixel 7) ' +
    'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 ' +
    'Mobile Safari/537.36',
  androidEdge:
    'Mozilla/5.0 (Linux; Android 14; Pixel 7) ' +
    'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 ' +
    'Mobile Safari/537.36 EdgA/120.0.2210.126',
  androidWeChat:
    'Mozilla/5.0 (Linux; Android 13; SM-S918B) ' +
    'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/116.0.0.0 ' +
    'Mobile Safari/537.36 MicroMessenger/8.0.42(0x28002a3d) ' +
    'NetType/WIFI Language/zh_CN',
  androidTablet:
    'Mozilla/5.0 (Linux; Android 14; Pixel Tablet) ' +
    'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
  harmonyPhone:
    'Mozilla/5.0 (Linux; Android 12; HarmonyOS 3.0; Phone) ' +
    'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/110.0.0.0 ' +
    'Mobile Safari/537.36 HuaweiBrowser/14.0',
  windowsTouch:
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) ' +
    'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
  linuxChrome:
    'Mozilla/5.0 (X11; Linux x86_64) ' +
    'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
  linuxFirefox:
    'Mozilla/5.0 (X11; Linux x86_64; rv:121.0) Gecko/20100101 Firefox/121.0',
  chrome99:
    'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) ' +
    'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/99.0.4844.51 Safari/537.36',
  chromebook:
    'Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) ' +
    'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
};

test('phones are blocked before any browser check', () => {
  const phones: Array<[string, GateEnv]> = [
    [
      'iPhone Safari',
      { userAgent: UA.iphoneSafari, screen: { width: 390, height: 844 } },
    ],
    [
      'iPhone Chrome (CriOS)',
      { userAgent: UA.iphoneCrios, screen: { width: 390, height: 844 } },
    ],
    [
      'iPhone WeChat WebView',
      { userAgent: UA.iphoneWeChat, screen: { width: 390, height: 844 } },
    ],
    [
      'iPhone desktop-mode',
      {
        userAgent: UA.macChrome,
        userAgentData: { mobile: false, platform: 'macOS' },
        maxTouchPoints: 5,
        screen: { width: 390, height: 844 },
        media: { [COARSE]: true, [FINE]: false },
      },
    ],
    [
      'Android phone Chrome',
      {
        userAgent: UA.androidPhone,
        userAgentData: { mobile: true, platform: 'Android' },
        screen: { width: 412, height: 915 },
      },
    ],
    [
      'Android phone Edge',
      {
        userAgent: UA.androidEdge,
        userAgentData: { mobile: true, platform: 'Android' },
        screen: { width: 412, height: 915 },
      },
    ],
    [
      'Android phone WeChat WebView',
      {
        userAgent: UA.androidWeChat,
        screen: { width: 412, height: 915 },
      },
    ],
    [
      'Android phone desktop-mode',
      {
        userAgent: UA.macChrome,
        userAgentData: { mobile: false, platform: 'Linux' },
        maxTouchPoints: 5,
        screen: { width: 412, height: 915 },
        media: { [COARSE]: true, [FINE]: false },
      },
    ],
    [
      'Chrome DevTools Device Toolbar phone emulation',
      {
        userAgent: UA.androidPhone,
        userAgentData: { mobile: true, platform: 'Android' },
        maxTouchPoints: 5,
        screen: { width: 412, height: 915 },
        media: { [COARSE]: true, [FINE]: false },
      },
    ],
    [
      'HarmonyOS phone',
      {
        userAgent: UA.harmonyPhone,
        screen: { width: 360, height: 780 },
      },
    ],
  ];

  for (const [name, env] of phones) {
    const result = resultFor(env);
    assert.equal(result.supported, false, `${name} must be blocked`);
    assert.equal(result.reason, 'phone', `${name} must be blocked as a phone`);
  }
});

test('tablets and desktop devices pass the phone gate', () => {
  const supported: Array<[string, GateEnv]> = [
    [
      'Android tablet',
      {
        userAgent: UA.androidTablet,
        userAgentData: { mobile: false, platform: 'Android' },
        maxTouchPoints: 10,
        screen: { width: 1600, height: 2560 },
        media: { [COARSE]: true, [FINE]: false },
      },
    ],
    [
      'Android tablet with external mouse and keyboard',
      {
        userAgent: UA.androidTablet,
        userAgentData: { mobile: false, platform: 'Android' },
        maxTouchPoints: 10,
        screen: { width: 1600, height: 2560 },
        media: { [COARSE]: true, [FINE]: true },
      },
    ],
    [
      'Windows touch laptop',
      {
        userAgent: UA.windowsTouch,
        userAgentData: { mobile: false, platform: 'Windows' },
        maxTouchPoints: 10,
        screen: { width: 1920, height: 1080 },
        media: { [COARSE]: true, [FINE]: false },
      },
    ],
    [
      'macOS Chrome narrow window',
      {
        userAgent: UA.macChrome,
        userAgentData: { mobile: false, platform: 'macOS' },
        screen: { width: 600, height: 800 },
      },
    ],
    [
      'Linux Chrome 600px narrow window',
      {
        userAgent: UA.linuxChrome,
        userAgentData: { mobile: false, platform: 'Linux' },
        maxTouchPoints: 0,
        screen: { width: 600, height: 800 },
      },
    ],
    [
      'Chromebook',
      {
        userAgent: UA.chromebook,
        userAgentData: { mobile: false, platform: 'Chrome OS' },
        maxTouchPoints: 10,
        screen: { width: 1366, height: 768 },
        media: { [COARSE]: true, [FINE]: true },
      },
    ],
  ];

  for (const [name, env] of supported) {
    const result = resultFor(env);
    assert.equal(result.supported, true, `${name} must be supported`);
    assert.equal(result.reason, null, `${name} must pass the phone gate`);
  }
});

test('iPad and non-Chromium desktops fall through to the browser gate', () => {
  const browsers: Array<[string, GateEnv]> = [
    [
      'iPad Safari',
      {
        userAgent: UA.ipadSafari,
        maxTouchPoints: 5,
        screen: { width: 820, height: 1180 },
        media: { [COARSE]: true, [FINE]: false },
      },
    ],
    [
      'iPad Chrome (CriOS)',
      {
        userAgent: UA.ipadCrios,
        maxTouchPoints: 5,
        screen: { width: 820, height: 1180 },
        media: { [COARSE]: true, [FINE]: false },
      },
    ],
    [
      'iPad desktop-class Safari',
      {
        userAgent: UA.macSafari,
        maxTouchPoints: 5,
        screen: { width: 1024, height: 1366 },
        media: { [COARSE]: true, [FINE]: false },
      },
    ],
    [
      'macOS Safari',
      { userAgent: UA.macSafari, screen: { width: 1440, height: 900 } },
    ],
    [
      'Linux Firefox',
      { userAgent: UA.linuxFirefox, screen: { width: 1920, height: 1080 } },
    ],
    [
      'Chrome 99',
      { userAgent: UA.chrome99, screen: { width: 1440, height: 900 } },
    ],
  ];

  for (const [name, env] of browsers) {
    const result = resultFor(env);
    assert.equal(result.supported, false, `${name} must be blocked`);
    assert.equal(
      result.reason,
      'browser',
      `${name} must be rejected by the browser gate`,
    );
  }
});

test('locale dictionary falls back to English and resolves the four locales', () => {
  const cases: Array<[string, string]> = [
    ['en', 'Desktop Browser Required'],
    ['zh-CN', '请在电脑端打开'],
    ['zh-TW', '請在電腦端開啟'],
    ['zh-HK', '請在電腦端開啟'],
    ['ja', 'PC ブラウザでご利用ください'],
    ['fr', 'Desktop Browser Required'],
  ];

  for (const [language, expected] of cases) {
    const { sandbox } = runGate({ userAgent: UA.iphoneSafari }, { language });
    assert.equal(
      sandbox.__ssb.strings.phoneTitle,
      expected,
      `locale ${language} must resolve ${expected}`,
    );
  }
});

test('preload hints are installed by the page that owns the instance', () => {
  const preloads = [
    { href: 'main.abcdef12.js', as: 'script', fetchPriority: 'high' },
    { href: 'canvaskit/chromium/canvaskit.wasm', as: 'fetch' },
  ];

  const supported = runGate(
    { userAgent: UA.macChrome, screen: { width: 1440, height: 900 } },
    { preloads },
  );
  // The gate itself must stay free of network requests: a waiting tab runs it
  // too, and only the page that wins the Web Lock may download the app
  // (docs/design/web_single_instance_design.md §4.1).
  assert.equal(supported.links.length, 0, 'the gate must not create hints');
  assert.equal(typeof supported.sandbox.__ssb.installPreloads, 'function');

  supported.sandbox.__ssb.installPreloads();
  assert.equal(supported.links.length, preloads.length);
  assert.equal(supported.links[0].rel, 'preload');
  assert.equal(supported.links[0].href, 'main.abcdef12.js');
  assert.equal(supported.links[0].as, 'script');
  assert.equal(supported.links[0].attributes?.fetchpriority, 'high');

  const missingManifest = runGate({
    userAgent: UA.macChrome,
    screen: { width: 1440, height: 900 },
  });
  missingManifest.sandbox.__ssb.installPreloads();
  assert.equal(missingManifest.links.length, 0);

  const blocked = runGate(
    { userAgent: UA.iphoneSafari, screen: { width: 390, height: 844 } },
    { preloads },
  );
  assert.equal(blocked.links.length, 0);
  assert.equal(blocked.sandbox.__ssb.gateResult.reason, 'phone');
  assert.equal(
    blocked.sandbox.__ssb.installPreloads,
    undefined,
    'a blocked page must not be able to install the hints',
  );
});

test('source index.html keeps the zero-waste loading contract', () => {
  const html = readIndex();
  assert.ok(
    !/<link\s+rel=["']preload["']\s+href=/i.test(html),
    'index.html must not contain static preload links',
  );
  assert.ok(
    !html.includes('<script src="flutter_bootstrap.js"'),
    'index.html must inject flutter_bootstrap.js dynamically',
  );
  assert.ok(
    !html.includes(
      '<script src="assets/packages/flutter_soloud/web/init_soloud.js"',
    ),
    'index.html must inject init_soloud.js dynamically',
  );
  assert.ok(html.includes('<!--SSB_PRELOADS-->'));
  assert.ok(html.includes('id="ssb-support-gate"'));
});

test('loader logo is an inline PNG thumbnail derived from the master logo', () => {
  const html = readIndex();
  const loaderMatch = /<div\b[^>]*\bid="ssb-loader"[^>]*>/i.exec(html);
  assert.ok(loaderMatch, 'index.html must contain the #ssb-loader container');
  const titleMatch = /<div\b[^>]*\bclass="ssb-title"[^>]*>/i.exec(html);
  assert.ok(titleMatch, 'index.html must contain the .ssb-title element');

  const regionStart = loaderMatch.index + loaderMatch[0].length;
  assert.ok(titleMatch.index > regionStart, '#ssb-loader must precede title');
  const region = html.slice(regionStart, titleMatch.index).trim();
  const beginMarker = '<!--SSB_LOADER_LOGO_BEGIN-->';
  const endMarker = '<!--SSB_LOADER_LOGO_END-->';
  assert.ok(
    region.startsWith(beginMarker) && region.endsWith(endMarker),
    'loader logo markup must be wrapped by the loader logo markers',
  );
  const inner = region
    .slice(beginMarker.length, region.length - endMarker.length)
    .trim();
  const imgTags = inner.match(/<img\b[^>]*>/gi) ?? [];
  assert.equal(
    imgTags.length,
    1,
    'loader logo area must contain exactly one <img>',
  );
  const tag = imgTags[0];
  assert.equal(inner, tag, 'loader logo area must not contain other markup');
  assert.ok(
    !/<svg\b/i.test(region),
    'loader logo area must not contain an SVG',
  );
  const attrs = new Map<string, string>();
  for (const match of tag.matchAll(
    /\b([a-zA-Z_:][-a-zA-Z0-9_:.]*)\s*=\s*"([^"]*)"/g,
  )) {
    const name = match[1].toLowerCase();
    assert.ok(!attrs.has(name), `duplicate loader logo attribute ${name}`);
    attrs.set(name, match[2]);
  }

  assert.equal(attrs.get('id'), 'ssb-loader-logo');
  assert.equal(attrs.get('width'), '64');
  assert.equal(attrs.get('height'), '64');
  assert.equal(attrs.get('alt'), '');
  assert.equal(attrs.get('aria-hidden'), 'true');
  assert.match(attrs.get('data-source-sha256') ?? '', /^[0-9a-f]{64}$/);
  assert.ok(!attrs.has('srcset'), 'loader logo must not define srcset');
  for (const value of attrs.values()) {
    assert.ok(
      !/^(?:https?:)?\/\//i.test(value),
      'loader logo must not reference external URLs',
    );
  }

  const src = attrs.get('src') ?? '';
  const prefix = 'data:image/png;base64,';
  assert.ok(src.startsWith(prefix), 'loader logo must use an inline PNG URI');
  const png = Buffer.from(src.slice(prefix.length), 'base64');
  assert.equal(png.subarray(0, 8).toString('hex'), '89504e470d0a1a0a');
  assert.equal(png.readUInt32BE(16), 128);
  assert.equal(png.readUInt32BE(20), 128);
});

test('manifest no longer requests a mobile landscape orientation', () => {
  const manifest = JSON.parse(
    fs.readFileSync(path.join(ROOT, 'web', 'manifest.json'), 'utf8'),
  );
  assert.equal(manifest.orientation, undefined);
});
