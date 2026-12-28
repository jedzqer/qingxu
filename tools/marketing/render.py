"""Regenerate Qingxu's illustrative marketing images with Pillow."""
import argparse
import base64
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont, ImageOps

ROOT = Path(__file__).resolve().parents[2]
INK = '#203e37'
MUTED = '#657a73'
GREEN = '#24765f'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--font', default='C:/Windows/Fonts/msyh.ttc')
    parser.add_argument('--bold-font', default='C:/Windows/Fonts/msyhbd.ttc')
    args = parser.parse_args()
    for font in (args.font, args.bold_font):
        if not Path(font).is_file():
            parser.error(f'Font missing: {font}. Supply a Chinese font path.')

    canvas = Image.new('RGB', (1440, 1080), '#edf3ef')
    draw = ImageDraw.Draw(canvas)

    def text(x, y, value, size=24, color=INK, bold=False):
        font = ImageFont.truetype(args.bold_font if bold else args.font, size)
        draw.text((x, y), value, font=font, fill=color)

    def box(bounds, fill='white', radius=20):
        draw.rounded_rectangle(bounds, radius, fill=fill)

    text(64, 34, '轻叙  /  Qingxu', 25, GREEN, True)
    text(64, 90, '让 AI 回复像一篇好读的文章', 54, bold=True)
    text(66, 170, '图文相伴，层次分明。把长回答，慢慢读。', 27, MUTED)
    box((48, 246, 704, 916))
    box((736, 246, 1392, 916))

    text(82, 274, '01  图文混排', 21, GREEN, True)
    text(82, 318, '沿着湖岸，走到落日里', 35, bold=True)
    text(82, 378, '从木栈道出发，在芦苇与湖光间慢下来。', 24)
    photo = Image.open(ROOT / 'marketing/assets/lakeside.png').convert('RGB')
    photo = ImageOps.fit(photo, (588, 296), method=Image.Resampling.LANCZOS)
    mask = Image.new('L', photo.size)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, 588, 296), 16, fill=255)
    canvas.paste(photo, (82, 432), mask)
    text(82, 744, '湖畔木栈道 · 原创生成配图', 20, MUTED)
    text(82, 796, '先看风景，再读路线', 27, bold=True)
    text(82, 844, '正文、配图与图注，让信息自然衔接。', 23, MUTED)

    text(770, 274, '02  清晰排版', 21, GREEN, True)
    text(770, 318, '把散步安排得从容一点', 35, bold=True)
    box((770, 382, 1358, 464), '#edf5f0', 14)
    text(792, 399, '2 公里', 29, GREEN, True)
    text(980, 399, '40 分钟', 29, GREEN, True)
    text(1200, 399, '轻松', 29, GREEN, True)
    draw.line((791, 510, 791, 708), fill='#c8ddd2', width=3)
    for y, time, title, detail in [
        (500, '16:00', '从码头出发', '沿湖向北走，转入木栈道。'),
        (593, '16:20', '木桥看芦苇', '在桥边坐一会儿，等风慢下来。'),
        (686, '16:40', '原路返回', '留点天光，回到岸边看落日。'),
    ]:
        draw.ellipse((784, y + 11, 798, y + 25), fill=GREEN)
        text(816, y, time, 23, GREEN, True)
        text(926, y, title, 25, bold=True)
        text(816, y + 40, detail, 22, MUTED)
    box((770, 784, 1358, 884), '#fbf1df', 14)
    text(792, 799, '给回程留点天光', 25, bold=True)
    text(792, 841, '日落前半小时返程，雨后留意湿滑。', 22)

    text(64, 950, 'Android / Windows  ·  WebDAV 增量同步  ·  开源 AI 聊天客户端', 25, GREEN, True)
    text(64, 996, 'github.com/jedzqer/qingxu', 23)
    text(876, 1001, '排版示意，非应用截图；效果取决于模型输出。', 17, MUTED)

    docs = ROOT / 'docs'
    assets = ROOT / 'marketing/assets'
    canvas.save(docs / 'reading-examples.png', optimize=True)
    canvas.save(assets / 'reading-poster.png', optimize=True)
    share = ImageOps.contain(canvas, (1200, 900), Image.Resampling.LANCZOS)
    share.save(assets / 'reading-share.jpg', quality=92, optimize=True)
    encoded = base64.b64encode((docs / 'reading-examples.png').read_bytes()).decode()
    (docs / 'reading-examples.svg').write_text(
        '<svg xmlns="http://www.w3.org/2000/svg" width="1440" height="1080" '
        'viewBox="0 0 1440 1080" role="img" aria-labelledby="title desc">'
        '<title id="title">轻叙图文混排与时间线排版示意</title>'
        '<desc id="desc">左半部分是湖畔配图、正文和图注，右半部分是指标、时间线和提醒。'
        '这是一张排版示意图，非应用截图。</desc>'
        f'<image width="1440" height="1080" href="data:image/png;base64,{encoded}"/>'
        '</svg>\n', encoding='utf-8')
    print('Generated README image, SVG compatibility copy, poster and sharing JPEG.')


if __name__ == '__main__':
    main()
