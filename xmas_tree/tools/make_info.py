"""Generate xmas_tree/package/info.html (launcher-embedded intro page, icon inlined).

Usage (repo root, after make_icon.py): python3 xmas_tree/tools/make_info.py
"""
import base64
import re
from pathlib import Path

PKG = Path(__file__).resolve().parents[1] / "package"

TEMPLATE = """<!doctype html>
<html lang="zh-CN">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>全息圣诞树 信息</title>
  <style>
    :root { --bg:#f6f8fb; --surface:#ffffff; --text:#0f172a; --muted:#64748b; --line:#e2e8f0; --accent:#0e9f8e; --soft:#ecfdf8; }
    * { box-sizing: border-box; }
    html, body { margin: 0; min-height: 100%; }
    body { font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", "PingFang SC", "Microsoft YaHei", sans-serif; color: var(--text); background: var(--bg); }
    .page { width: min(960px, 100%); margin: 0 auto; padding: 14px; }
    .top { display: grid; grid-template-columns: 64px minmax(0,1fr) auto; gap: 14px; align-items: center; padding: 16px; background: var(--surface); border: 1px solid var(--line); border-radius: 10px; box-shadow: 0 14px 36px rgba(15,23,42,.08); }
    .icon { width: 64px; height: 64px; border-radius: 16px; box-shadow: 0 10px 24px rgba(15,23,42,.14); object-fit: cover; background: #05070d; }
    .kicker { margin: 0 0 4px; color: var(--accent); font-size: 13px; font-weight: 800; }
    h1 { margin: 0; font-size: 30px; line-height: 1.1; }
    .summary { margin: 8px 0 0; color: #475569; font-size: 15px; line-height: 1.5; }
    .lang-toggle { min-width: 64px; min-height: 44px; border: 1px solid #99e6da; border-radius: 10px; background: var(--soft); color: var(--accent); font-size: 14px; font-weight: 800; cursor: pointer; }
    .lang-toggle:focus-visible { outline: 3px solid rgba(14,159,142,.35); outline-offset: 2px; }
    .grid { display: grid; grid-template-columns: minmax(0,1.4fr) minmax(0,1fr); gap: 14px; margin-top: 14px; }
    .panel { padding: 16px; background: var(--surface); border: 1px solid var(--line); border-radius: 10px; }
    h2 { margin: 0 0 12px; font-size: 17px; }
    .list { margin: 0; padding: 0; list-style: none; display: grid; gap: 10px; }
    .list li { display: grid; grid-template-columns: 26px minmax(0,1fr); gap: 10px; align-items: start; }
    .badge { display: inline-grid; place-items: center; width: 26px; height: 26px; border-radius: 8px; background: var(--soft); color: var(--accent); font-weight: 800; font-size: 13px; }
    .list strong { display: block; font-size: 15px; }
    .list span span { color: var(--muted); font-size: 14px; line-height: 1.5; }
    .keys { margin: 0; display: grid; grid-template-columns: auto minmax(0,1fr); gap: 8px 12px; font-size: 14px; }
    .keys dt { font-weight: 800; color: var(--accent); }
    .keys dd { margin: 0; color: #334155; }
    .meta { display: grid; gap: 10px; margin-top: 14px; }
    .meta-item { display: flex; justify-content: space-between; gap: 12px; padding: 10px 12px; border: 1px solid var(--line); border-radius: 8px; font-size: 14px; }
    .label { color: var(--muted); }
    .value { font-weight: 700; }
    .note { margin: 12px 0 0; color: var(--muted); font-size: 13px; line-height: 1.5; }
    body[data-lang="zh"] .en, body[data-lang="en"] .zh { display: none; }
    @media (max-width: 640px) { .grid { grid-template-columns: 1fr; } .top { grid-template-columns: 56px minmax(0,1fr); } .icon { width: 56px; height: 56px; } .lang-toggle { grid-column: 1 / -1; } }
  </style>
</head>
<body data-lang="zh">
  <main class="page">
    <section class="top" aria-labelledby="title">
      <img src="data:image/png;base64,{icon}" class="icon" width="64" height="64" alt="全息圣诞树 应用图标" data-alt-zh="全息圣诞树 应用图标" data-alt-en="Holo Xmas Tree app icon">
      <div>
        <p class="kicker zh">棱镜全息动画</p><p class="kicker en">Prism hologram animation</p>
        <h1 id="title"><span class="zh">全息圣诞树</span><span class="en">Holo Xmas Tree</span></h1>
        <p class="summary zh">纯黑透明底上，一棵会旋转的 3D 粒子圣诞树悬浮在棱镜里：螺旋灯带、闪烁的树顶星、飘落的雪花、不时绽放的烟花，左下角还有时钟。</p>
        <p class="summary en">A rotating 3D particle Christmas tree floating in the prism on a transparent (pure black) background, with a spiral garland, twinkling star, falling snow, starburst fireworks and a clock in the lower-left corner.</p>
      </div>
      <button class="lang-toggle" type="button" data-lang-toggle aria-label="Switch to English">EN</button>
    </section>
    <div class="grid">
      <section class="panel" aria-labelledby="feature-title">
        <h2 id="feature-title"><span class="zh">功能说明</span><span class="en">Features</span></h2>
        <ul class="list zh">
          <li><span class="badge">1</span><span><strong>3D 粒子树</strong><span>六百颗彩色光点组成的圆锥树缓慢旋转，背面变暗，随机闪白。</span></span></li>
          <li><span class="badge">2</span><span><strong>灯带、光环与树顶星</strong><span>灯带绕树五圈，有光点自上而下流动；树底一圈光环；树顶的小八角星带棱镜彩边，不时有亮点旋出或绕圈流回星芯。</span></span></li>
          <li><span class="badge">3</span><span><strong>放射状烟花</strong><span>左右自动轮流绽放，青色为主、夹杂红黄点缀的放射线，受重力自然下垂后闪烁熄灭。</span></span></li>
          <li><span class="badge">4</span><span><strong>六角雪花</strong><span>大中小三档像素雪花近大远小、近快远慢地飘落。</span></span></li>
          <li><span class="badge">5</span><span><strong>角落时钟</strong><span>左下角两行青色小字：上行 24 小时制时分，冒号每秒闪一下；下行日期，如 DEC 13 SUN。联网后按系统时区经 NTP 自动对时，对时前显示 --:--。</span></span></li>
        </ul>
        <ul class="list en">
          <li><span class="badge">1</span><span><strong>3D particle tree</strong><span>600 colored dots form a slowly rotating cone; the back side dims and dots twinkle white.</span></span></li>
          <li><span class="badge">2</span><span><strong>Garland, ring and star</strong><span>A spiral garland wraps the tree with a light pulse flowing down; a ring circles the base; the small eight-point top star has prism-colored fringes, with sparkles that spin out or circle back into its core.</span></span></li>
          <li><span class="badge">3</span><span><strong>Starburst fireworks</strong><span>Launched automatically left and right: mostly cyan rays with red and gold accents, drooping under gravity before they sparkle out.</span></span></li>
          <li><span class="badge">4</span><span><strong>Hexagonal snow</strong><span>Three sizes of pixel snowflakes drift down with parallax.</span></span></li>
          <li><span class="badge">5</span><span><strong>Corner clock</strong><span>Two small cyan lines in the lower-left corner: 24-hour time with a blinking colon, and the date such as DEC 13 SUN. Syncs over NTP in the system time zone once online; shows --:-- until then.</span></span></li>
        </ul>
      </section>
      <section class="panel" aria-labelledby="info-title">
        <h2 id="info-title"><span class="zh">按键</span><span class="en">Keys</span></h2>
        <dl class="keys zh">
          <dt>上 / 下</dt><dd>在左侧 / 右侧放一发烟花</dd>
          <dt>左 / 右</dt><dd>调整树的转速和方向</dd>
        </dl>
        <dl class="keys en">
          <dt>Up / Down</dt><dd>Launch a firework on the left / right</dd>
          <dt>Left / Right</dt><dd>Change tree spin speed and direction</dd>
        </dl>
        <div class="meta">
          <div class="meta-item"><span class="label zh">安装包大小</span><span class="label en">Package size</span><span class="value zh">约 {size_kb} KB</span><span class="value en">About {size_kb} KB</span></div>
          <div class="meta-item"><span class="label zh">版本号</span><span class="label en">Version</span><span class="value">{version}</span></div>
        </div>
        <p class="note zh">黑色像素在棱镜里是透明的，画面底色保持纯黑。</p><p class="note en">Black pixels are transparent in the prism, so the background stays pure black.</p>
      </section>
    </div>
  </main>
  <script>
    (function () {
      var body = document.body;
      var toggle = document.querySelector("[data-lang-toggle]");
      var img = document.querySelector("[data-alt-zh]");
      var lang = "zh";
      try { lang = localStorage.getItem("xmas_tree.info.lang") || lang; } catch (err) { lang = "zh"; }
      function applyLang(next) {
        lang = next === "en" ? "en" : "zh";
        body.setAttribute("data-lang", lang);
        document.documentElement.lang = lang === "zh" ? "zh-CN" : "en";
        document.title = lang === "zh" ? "全息圣诞树 信息" : "Holo Xmas Tree Info";
        if (toggle) { toggle.textContent = lang === "zh" ? "EN" : "中文"; toggle.setAttribute("aria-label", lang === "zh" ? "Switch to English" : "切换到中文"); }
        if (img) { img.alt = lang === "zh" ? img.getAttribute("data-alt-zh") : img.getAttribute("data-alt-en"); }
        try { localStorage.setItem("xmas_tree.info.lang", lang); } catch (err) {}
      }
      if (toggle) { toggle.addEventListener("click", function () { applyLang(lang === "zh" ? "en" : "zh"); }); }
      applyLang(lang);
    })();
  </script>
</body>
</html>
"""


def main():
    icon = base64.b64encode((PKG / "main.png").read_bytes()).decode()
    version = re.search(r"^version\s*=\s*(\S+)", (PKG / "app.info").read_text(), re.M).group(1)
    size = sum(p.stat().st_size for p in PKG.iterdir() if p.is_file() and p.name != "info.html")
    html = TEMPLATE.replace("{icon}", icon).replace("{version}", version).replace(
        "{size_kb}", str(round((size + 12000) / 1024)))
    out = PKG / "info.html"
    out.write_text(html, encoding="utf-8")
    head = out.read_bytes()[:1024]
    assert b'<meta charset="utf-8">' in head
    print(out, len(html))


if __name__ == "__main__":
    main()
