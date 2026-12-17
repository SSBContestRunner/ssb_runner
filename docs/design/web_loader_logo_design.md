# Web 加载页 Logo 修复方案与验收步骤

> **待实施**。基于 `d096a44`。本文只覆盖 Flutter 首帧之前的 Web 加载页。
> 第 2 节定义的同步命令需要先实现，再运行第 3 节的验收步骤。

[此前的 Web 图标更新](https://github.com/SSBContestRunner/ssb_runner/pull/83)替换了 favicon 和应用图标。[加载页](../../web/index.html#L515-L525)仍然单独绘制无线电图标，因此只更新应用图标无法修复加载页。

## 1. 确认范围和基线

**目标**　在 Web 显示「正在下载应用…」时，标题上方应显示蓝底、白色戴耳麦操作员和电脑。此后只维护 `assets/logo/logo.png` 一份母图。更换母图后，漏同步、错图或产物丢图都必须自动阻止发布。

- 调研基线为应用 `d096a44`、应用锁定的 `assets` 子模块 `f7d1fbd`。以当前分支的子模块指针为准。不要从旁边的 `../ssb_runner_assets` 复制，不要使用 `--remote` 更新子模块。
- 在 [web/index.html](../../web/index.html) 搜索 `id="ssb-loader"`。其首个子元素就是手画的无线电 SVG，基线为第 516–524 行。[web/flutter_bootstrap.js](../../web/flutter_bootstrap.js) 调用 `ssb.stage('app')` 后显示「正在下载应用…」，收到 `flutter-first-frame` 后调用 `ssb.done()` 移除加载层。
- [pubspec.yaml 第 140–142 行](../../pubspec.yaml#L140-L142)说明了母图的用途。彩色 PNG 是 1328×1328，当前为 68,757 字节。直接内嵌原图会产生 91,676 个 Base64 字符。透明底黑色 `logo_mark.png` 用于 Flutter 运行时。不要把它直接放在深蓝色背景上。
- 只改首帧前的 HTML 加载图和对应的生成、检查逻辑。保留现有标题、进度、失败重试、手机拦截、多标签等待和首帧淡出。不要改 Flutter 的 `_BootSplash`、分享页、favicon、PWA 图标、应用根目录的 pubspec、SW、部署配置或子模块指针。不要把任何源图路径写进浏览器请求。
- 选择**提交小尺寸内嵌图，构建时自动校验**。直接运行 Flutter 的开发环境也能显示同一张图。[手机拦截页](web_phone_unsupported_design.md)和[多标签等待页](web_single_instance_design.md)无需发起新的图片请求。代价是 HTML 略增，母图换版后需执行一次同步。不要在每次构建时悄悄改写受版本管理的文件。

### 建立专用工作区

按仓库 [AGENTS.md](../../AGENTS.md) 工作。在主工作树中打开 Bash，以下 Bash 代码块在同一个会话执行。先查看工作树列表，确认首项为主仓库且在 main。若分支或路径已被占用，另取唯一名称，禁止接管现有工作树。

```bash
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
git worktree list
test "$(git branch --show-current)" = main
if test -d .fvm/flutter_sdk; then
  FLUTTER_ROOT="$(cd .fvm/flutter_sdk && pwd -P)"
  export FLUTTER_ROOT
  export PATH="$FLUTTER_ROOT/bin:$PATH"
fi
command -v flutter
command -v dart
branch="codex/web-loader-logo-$(date +%Y%m%d%H%M%S)"
wt="$HOME/.codex/worktrees/${branch#codex/}/ssb_contest_runner"
git fetch origin main
git worktree add --no-track -b "$branch" "$wt" origin/main
cd "$wt"
git rev-parse --show-toplevel
git branch --show-current
test "$(git rev-parse --show-toplevel)" = "$(pwd -P)"
test "$(git branch --show-current)" = "$branch"
git submodule update --init --recursive --depth 1 -- assets
test "$(git rev-parse HEAD:assets)" = "$(git -C assets rev-parse HEAD)"
test -s assets/logo/logo.png
file assets/logo/logo.png
dart --version
flutter pub get
```

基线使用 Flutter 3.50.2 和 Dart 3.14.2。若版本有变化，以任务工作树中的 `.fvmrc` 和 `tool/web/worker/assets.json` 为准。子模块获取失败时先解决访问问题，禁止借用旧图或回退到 SVG。

## 2. 按顺序实现

### A. 替换 HTML 的图标区域

只替换 `#ssb-loader` 开头到 `.ssb-title` 之间的旧 SVG。原位置先放以下两个独占一行的注释，每个只允许出现一次，保留四个空格缩进。第 B 步的生成器将填充中间内容。

```html
    <!--SSB_LOADER_LOGO_BEGIN-->
    <!--SSB_LOADER_LOGO_END-->
```

在现有 style 内为 `#ssb-loader-logo` 指定 `display: block`、`flex: none`、`margin: 4px`、`border-radius: 16px`。生成的 img 宽高均为 64，含外边距占 72×72 CSS 像素。原 SVG 的图形可见宽度为 72 × 56 ÷ 64 = 63，新的可见宽度取 64。保留原有 16px 布局间距。不得增加滤镜、二次底色、JS 加载、额外 preload 或外链备用图。

### B. 在独立 Web builder 中新增可重复的同步命令

1. 仅在 `tool/web/builder/pubspec.yaml` 的 dependencies 加入 `image: ^4.13.1`，用 `(cd tool/web/builder && dart pub get)` 生成该包的锁文件。同步修正该文件里只依赖 crypto 和 path 的旧注释。不要引入系统图像工具。
2. 新增 `tool/web/builder/lib/loader_logo.dart`。共享函数接收仓库根目录，使用 `p.join` 读取固定相对路径 `assets/logo/logo.png`。用 `image.decodePng` 解码，拒绝缺失、无效、非正方形或边长小于 128 的源图。用 `copyResize`、`Interpolation.average` 缩为 128×128，供 2 倍像素密度屏幕使用。再用 `encodePng(level: 9)` 和 `base64Encode` 生成单行数据。禁止手写或从其他图标提取 Base64。
3. 两标记之间只生成以下一行。花括号内容必须替换为实际结果。摘要为母图原始文件字节的 SHA-256，使用已有的 `crypto` 包。不要硬编码本次母图摘要。

```html
    <img id="ssb-loader-logo" width="64" height="64" alt="" aria-hidden="true" data-source-sha256="{64位小写十六进制}" src="data:image/png;base64,{缩略图数据}">
```

4. 新增 `tool/web/builder/bin/loader_logo.dart`，从 `tool/web/builder` 目录运行。可用 `p.normalize(p.absolute('../../..'))` 定位根目录并验证根目录结构。下列为**新增命令接口**，参数不合法必须退出非零。

| 参数 | 行为 |
| --- | --- |
| `--write` | 只更新源码 `web/index.html` 两标记之间的内容。保留其他字节和换行。内容一致时不写文件。 |
| `--check` | 只读校验源码。 |
| `--check --html=/绝对路径/index.html` | 只读校验指定 HTML，始终与本仓库的母图比较。禁止与 `--write` 同用。 |

5. 校验必须在源码和构建产物中执行同一套检查。标记必须唯一、顺序正确、位于加载容器起始标签和标题之间，区域外不得夹带旧 SVG 或第二个图标。检查 img 唯一、属性、母图摘要、PNG 数据 URI、解码后的尺寸。**将内嵌 PNG 解码后的 RGBA 逐字节与当次从母图缩放出的 RGBA 比较**。不能只检查摘要或字符串前缀。比较像素可以容忍不同平台 PNG 压缩字节的差异。标记丢失、重复或错位时连写入模式也必须失败，不得猜测替换范围。
6. 失败时在 stderr 输出目标文件、具体原因和修复命令，退出非零。禁止仅用 Dart `assert`。成功时打印被校验文件、源图摘要和内嵌 PNG 字节数，便于验收。

### C. 接入已有流程

- [build_web.dart](../../tool/web/builder/bin/build_web.dart) 的 `main` 已经解析了 `repoRoot` 和 `out`。在第一次调用 `_workerTool` 前检查源 HTML。现有 `_validate` 调用之后再检查 `p.join(out.path, 'index.html')`，检查通过后才允许输出成功摘要。不要硬编码 `build/web`。失败必须传递为进程非零退出。现有 CI、Security 和 Deploy Web 都调用这个 builder，无需新增工作流。
- [run_web_dev.dart](../../tool/web/builder/bin/run_web_dev.dart) 在得到 `repoRoot` 后、编译 worker 前调用同一个源码检查。普通 `flutter run` 直接读取已提交的 HTML，不执行这道检查。
- 在 [web-support-gate.test.ts](../../deploy/cloudflare/test/web-support-gate.test.ts) 追加一条测试，复用 `readIndex()`。截取 `#ssb-loader` 起始标签与 `.ssb-title` 之间的片段，断言去掉注释和空白后只有一个 img，具有指定 id、尺寸、空 alt、aria-hidden 和内嵌 PNG，且无 srcset、外链或 SVG。已有门禁测试继续保留。该测试只读源 HTML，像素由 builder 检查。
- 如果同步说明文档，限于修改 `docs/design/web_phone_unsupported_design.md` 和 `docs/design/web_static_deployment_design.md` 中对应旧 SVG 的描述。将其更新为「来自 assets/logo/logo.png 的内嵌缩略图」并记录同步命令。不要承诺旧文档里的体积数字。
- 所有代码注释、提交信息、PR 描述用英文。完成 A、B、C 后才进入下节。

## 3. 可执行验收

### 正向检查

从任务工作树根目录执行。先在独立包内对新增或修改的 Dart 文件执行 `dart format`。Node 使用与 CI 一致的 24 主版本。确认该工作树的 `build/web` 为可重新生成的目录，builder 会重建它。

```bash
set -euo pipefail
logo_tool() { (cd tool/web/builder && dart run bin/loader_logo.dart "$@"); }
logo_tool --write
logo_tool --check
before="$(git hash-object web/index.html)"
logo_tool --write
test "$before" = "$(git hash-object web/index.html)"
(cd tool/web/builder && dart pub get --enforce-lockfile && dart analyze --fatal-infos --fatal-warnings)
dart format --output=none --set-exit-if-changed tool/web/builder
(cd deploy/cloudflare && npm ci && npm run test:web-gate && npm run lint)
(cd tool/web/builder && dart run bin/build_web.dart --output=build/web --base-href=/)
logo_tool --check --html="$PWD/build/web/index.html"
test "$before" = "$(git hash-object web/index.html)"
git diff --check
git status --short
```

每条命令都应返回 0。以下独立检查使用 Python 标准库，只读取文件。它确认源码与产物内嵌的是同一个缩略图，摘要来自当前母图。它不替代 builder 的像素检查。

```bash
python3 - <<'PY'
from pathlib import Path
from html.parser import HTMLParser
from hashlib import sha256
import base64, struct

class Parser(HTMLParser):
    def __init__(self):
        super().__init__()
        self.marks = []
    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        if tag == 'img' and a.get('id') == 'ssb-loader-logo':
            self.marks.append(a)

master = sha256(Path('assets/logo/logo.png').read_bytes()).hexdigest()
images = []
for name in ('web/index.html', 'build/web/index.html'):
    parser = Parser()
    parser.feed(Path(name).read_text(encoding='utf-8'))
    assert len(parser.marks) == 1, name
    a = parser.marks[0]
    assert a['width'] == a['height'] == '64' and a['alt'] == ''
    assert a['aria-hidden'] == 'true' and a['data-source-sha256'] == master
    prefix, payload = a['src'].split(',', 1)
    assert prefix == 'data:image/png;base64' and 'srcset' not in a
    png = base64.b64decode(payload, validate=True)
    assert png[:8] == b'\x89PNG\r\n\x1a\n'
    assert struct.unpack('>II', png[16:24]) == (128, 128)
    images.append(png)
    print(name, len(png), 'bytes', sha256(png).hexdigest())
assert images[0] == images[1]
PY
```

### 反向检查

只在临时目录造坏样本，禁止改动子模块。先让正确副本通过，排除路径故障。错图用 Python 标准库生成合法的 128×128 纯色 PNG，故意保留正确的母图摘要、标签和尺寸，专门验证像素检查。

```bash
python3 - <<'PY'
from pathlib import Path
from tempfile import TemporaryDirectory
import base64, re, struct, subprocess, zlib

def chunk(t, b):
    return struct.pack('>I', len(b)) + t + b + struct.pack('>I', zlib.crc32(t+b))

header = struct.pack('>IIBBBBB', 128, 128, 8, 6, 0, 0, 0)
rows = (b'\0' + b'\xff\0\0\xff' * 128) * 128
png = (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', header)
       + chunk(b'IDAT', zlib.compress(rows)) + chunk(b'IEND', b''))
wrong = base64.b64encode(png).decode()
html = Path('web/index.html').read_text(encoding='utf-8')
begin = '<!--SSB_LOADER_LOGO_BEGIN-->'
end = '<!--SSB_LOADER_LOGO_END-->'
left, tail = html.split(begin)
block, right = tail.split(end)
bad, count = re.subn(r'data:image/png;base64,[A-Za-z0-9+/=]+',
                     'data:image/png;base64,' + wrong, block)
assert count == 1 and bad != block
cases = {
    'valid': html,
    'wrong-pixels': left + begin + bad + end + right,
    'missing-marker': html.replace(end, ''),
    'duplicate-marker': html.replace(begin, begin + begin),
    'old-svg': left + '<svg></svg>' + begin + block + end + right,
}
with TemporaryDirectory() as tmp:
    for label, data in cases.items():
        f = Path(tmp).resolve() / (label + '.html')
        f.write_text(data, encoding='utf-8')
        result = subprocess.run(['dart', 'run', 'bin/loader_logo.dart',
                                 '--check', '--html=' + str(f)],
                                cwd='tool/web/builder')
        assert (result.returncode == 0) == (label == 'valid'), label
        assert f.read_text(encoding='utf-8') == data, label
        print(label, result.returncode)
PY
```

整个 Python 验收脚本应返回 0。逐项核对其输出，防止把路径或解码错误当成像素校验成功。

| 样本 | 子进程退出码 | 预期结果 |
| --- | --- | --- |
| `valid` | 0 | 正确副本通过检查 |
| `wrong-pixels` | 非零 | 源图摘要与尺寸正确，缩略图像素不匹配 |
| `missing-marker` | 非零 | 缺少结束标记 |
| `duplicate-marker` | 非零 | 开始标记重复 |
| `old-svg` | 非零 | 标题前仍有第二个图标 |

### 浏览器检查

1. 在根目录启动 `python3 -m http.server 8765 --bind 127.0.0.1 --directory build/web`。使用新的 Chrome 桌面浏览器配置，测试地址为 `http://127.0.0.1:8765/`。此服务器只用来检查早期加载层，不模拟生产的跨源隔离响应头。
2. 在首次访问前打开 DevTools，在 Network request blocking 加入 `*main.*.js` 并启用拦截，随后访问页面。不要拦截 `flutter_bootstrap.js`。在加载或失败状态下截图，应看到唯一的蓝底白色操作员，居中、无拉伸、无旧无线电图标。控制台执行以下检查，返回值必须为 true。

```js
(() => {
  const el = document.querySelector('#ssb-loader > #ssb-loader-logo')
  if (!el || el !== document.querySelector('#ssb-loader').firstElementChild) return false
  const box = el.getBoundingClientRect()
  return el.complete && el.naturalWidth === 128 && el.naturalHeight === 128 &&
    box.width === 64 && box.height === 64 && el.currentSrc.startsWith('data:image/png;base64,') &&
    !document.querySelector('#ssb-loader svg') &&
    document.querySelectorAll('#ssb-loader img').length === 1
})()
```

3. 取消请求拦截。另起终端在同一工作树使用相同 Flutter SDK，运行 `(cd tool/web/builder && dart run bin/run_web_dev.dart)`。确认开发模式显示相同图标，正常启动有进度，首帧后加载层消失。开启第二个同源标签页，等待页面的图标相同。关闭第二个标签页。
4. 在新的浏览器上下文中先启用手机模拟，使用 iPhone UA，禁用缓存再打开静态页面。确认拦截提示与同一图标可见，Network 中没有加载图标触发的额外 HTTP 请求，也没有 Flutter bootstrap、主脚本、CanvasKit 或数据库 WASM 请求。浏览器自身的 favicon 请求应单独看待。结束本次启动的本地服务。

## 4. 交付和以后换图

- 记录母图摘要、缩略图字节数、两次生成是否相同、源码与产物校验结果、五组样本退出码、桌面与手机截图。未执行的检查逐项标明原因，不得写成已通过。
- 审核 `git diff` 和 `git status --short`。按 AGENTS.md 只用明确路径暂存本任务文件。建议提交 `fix(web): derive the inline loader icon from the assets logo`。推送任务分支，向 main 创建英文、可直接评审的 PR，核对 `gh pr view --json isDraft,baseRefName,url` 返回 false 和 main，最后 `git status -sb` 确认工作树干净且与上游同步。
- 今后更新母图时，在更新应用锁定的 assets 指针后，从项目根目录运行 `(cd tool/web/builder && dart pub get && dart run bin/loader_logo.dart --write && dart run bin/loader_logo.dart --check)`，把生成的 `web/index.html` 一起提交。未同步的旧图应被构建自动拒绝。
