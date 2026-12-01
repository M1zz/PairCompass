#!/usr/bin/env python3
"""서로나침반 마케팅 스크린샷: HTML → 헤드리스 Chrome, 언어마다 따로.

원본: docs/screenshots/raw/<언어>/<장면>.png  (scripts/capture_screenshots.sh 가 찍는다)
출력: docs/screenshots/marketing/<언어>/NN-<장면>.png  (1242×2688, 제출 규격)

사용: python3 scripts/make_marketing_screenshots.py [언어 ...]
"""
import pathlib
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
RAW = ROOT / "docs" / "screenshots" / "raw"
OUT = ROOT / "docs" / "screenshots" / "marketing"
WORK = pathlib.Path("/tmp") / "paircompass-shots"
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
W, H = 1242, 2688

# (번호-이름, 원본 장면, 배치, 헤드라인, 서브카피)
SHOTS = {
    "ko": [
        ("01-mutual", "mutual", "hero", "멀리 있어도<br>서로 마주보기", "둘이 동시에 서로를 향하면<br>폰이 함께 울려요"),
        ("02-facing-me", "facingMe", "tilt", "그 사람이 지금<br>나를 보고 있어요", "누가 먼저 돌아섰는지<br>바로 알려 줘요"),
        ("03-aiming", "aiming", "hero", "화살표 하나가<br>그 사람 쪽을 가리켜요", "앱이 닫혀 있어도<br>마주보자고 부를 수 있어요"),
        ("04-group", "group", "tilt", "가입 없이<br>코드 하나로", "정확한 위치는 보내지 않아요"),
    ],
    "en": [
        ("01-mutual", "mutual", "hero", "Face each other,<br>however far apart", "Turn toward each other<br>and both phones respond"),
        ("02-facing-me", "facingMe", "tilt", "They're facing<br>you right now", "See the moment<br>they turn your way"),
        ("03-aiming", "aiming", "hero", "One arrow points<br>to your person", "Ask them to face you,<br>even if their app is closed"),
        ("04-group", "group", "tilt", "No sign-up.<br>Just one code.", "Your exact location<br>is never sent"),
    ],
}

BASE_CSS = f"""
* {{ margin:0; padding:0; box-sizing:border-box; }}
html,body {{ width:{W}px; height:{H}px; overflow:hidden; }}
body {{ font-family:-apple-system, "Apple SD Gothic Neo", sans-serif; position:relative;
  background: radial-gradient(ellipse at 50% 72%, #1d2a4a 0%, #0b0e1a 58%, #06070d 100%); }}
.glow {{ position:absolute; left:50%; top:62%; width:1500px; height:1500px; transform:translate(-50%,-50%);
  background: radial-gradient(circle, rgba(255,150,60,.16) 0%, rgba(80,150,255,.10) 35%, transparent 65%); }}
.headline {{ position:relative; font-size:104px; font-weight:800; color:#f5f6fa; letter-spacing:-2px;
  line-height:1.18; text-align:center; margin-top:250px; padding:0 60px; }}
.sub {{ position:relative; font-size:50px; font-weight:500; color:#9aa3b8; letter-spacing:-.5px;
  line-height:1.3; text-align:center; margin-top:44px; }}
.wrap {{ position:absolute; left:0; right:0; display:flex; justify-content:center; }}
.phone {{ background:#111318; border-radius:118px; border:3px solid #3b3f4a; padding:24px;
  box-shadow: 0 0 140px rgba(90,150,255,.25), 30px 60px 110px rgba(0,0,0,.6); }}
.phone img {{ width:100%; display:block; border-radius:94px; }}
"""

LAYOUTS = {
    # 정면 대형, 아래로 블리드
    "hero": ".wrap { top:1030px; } .phone { width:960px; }",
    # 살짝 기운 폰, 아래로 블리드
    "tilt": ".wrap { top:1060px; perspective:2600px; } .phone { width:900px; transform:rotateY(-12deg) rotateZ(2deg); }",
}

HTML = """<!doctype html><html><head><meta charset="utf-8"><style>{css}</style></head>
<body><div class="glow"></div><div class="headline">{headline}</div><div class="sub">{sub}</div>
<div class="wrap"><div class="phone"><img src="{img}"></div></div></body></html>"""


def render(lang):
    out_dir = OUT / lang
    out_dir.mkdir(parents=True, exist_ok=True)
    WORK.mkdir(parents=True, exist_ok=True)
    for name, scene, layout, headline, sub in SHOTS[lang]:
        src = RAW / lang / f"{scene}.png"
        html = WORK / f"{lang}-{name}.html"
        html.write_text(HTML.format(css=BASE_CSS + LAYOUTS[layout], headline=headline, sub=sub,
                                    img=src.as_uri()), encoding="utf-8")
        png = out_dir / f"{name}.png"
        subprocess.run([CHROME, "--headless=new", f"--screenshot={png}", f"--window-size={W},{H}",
                        "--force-device-scale-factor=1", "--hide-scrollbars", "--disable-gpu",
                        "--allow-file-access-from-files", html.as_uri()],
                       check=True, capture_output=True)
        print("rendered", png.relative_to(ROOT))


if __name__ == "__main__":
    for lang in (sys.argv[1:] or SHOTS.keys()):
        render(lang)
