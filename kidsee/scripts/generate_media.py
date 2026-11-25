"""
Generate original demo artwork, video and audio for the family learning app.

Everything produced here is synthetic: gradients, geometric shapes and simple
sine-wave melodies. No third-party artwork, footage or music is used.
"""
from __future__ import annotations

import json
import math
import os
import random
import struct
import subprocess
import sys
import wave
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parents[1]
SERVER = ROOT / "server"
MEDIA = SERVER / "data" / "media"
VIDEO_DIR = MEDIA / "videos"
AUDIO_DIR = MEDIA / "audio"
COVER_DIR = MEDIA / "covers"
AUDIO_COVER_DIR = MEDIA / "audio-covers"
RAW_DIR = SERVER / "data" / "raw"

FFMPEG = os.environ.get("FFMPEG", "ffmpeg")
FONT_CN = "C:/Windows/Fonts/msyhbd.ttc"
FONT_EN = "C:/Windows/Fonts/arialbd.ttf"

VIDEO_SECONDS = 24
AUDIO_SECONDS = 60
FPS = 24


def font(size: int, cn: bool = True) -> ImageFont.FreeTypeFont:
    path = FONT_CN if cn and Path(FONT_CN).exists() else FONT_EN
    try:
        return ImageFont.truetype(path, size)
    except OSError:
        return ImageFont.load_default()


def hex_rgb(value: str) -> tuple[int, int, int]:
    value = value.lstrip("#")
    return tuple(int(value[i : i + 2], 16) for i in (0, 2, 4))


def mix(a: tuple[int, int, int], b: tuple[int, int, int], t: float) -> tuple[int, int, int]:
    return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3))


def gradient(size: tuple[int, int], top: str, bottom: str) -> Image.Image:
    w, h = size
    top_rgb, bottom_rgb = hex_rgb(top), hex_rgb(bottom)
    img = Image.new("RGB", size)
    px = img.load()
    for y in range(h):
        t = y / max(1, h - 1)
        color = mix(top_rgb, bottom_rgb, t)
        for x in range(w):
            px[x, y] = color
    return img


def rounded_panel(img: Image.Image, xy, radius, fill, outline=None, width=1):
    overlay = Image.new("RGBA", img.size, (0, 0, 0, 0))
    draw = ImageDraw.Draw(overlay)
    draw.rounded_rectangle(xy, radius=radius, fill=fill, outline=outline, width=width)
    return Image.alpha_composite(img.convert("RGBA"), overlay)


def poster(series: dict, episode: dict, size=(1280, 720)) -> Image.Image:
    img = gradient(size, series["color_a"], series["color_b"]).convert("RGBA")
    w, h = size
    layer = Image.new("RGBA", size, (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    rng = random.Random(series["slug"] + episode["slug"])
    for _ in range(9):
        r = rng.randint(int(w * 0.06), int(w * 0.2))
        x = rng.randint(-r, w)
        y = rng.randint(-r, h)
        color = rng.choice([(255, 255, 255, 34), (255, 238, 190, 30), (30, 70, 80, 22)])
        d.ellipse((x, y, x + 2 * r, y + 2 * r), fill=color)
    # Soft dark band at the bottom for readable type.
    band = Image.new("RGBA", size, (0, 0, 0, 0))
    bd = ImageDraw.Draw(band)
    for i in range(int(h * 0.45)):
        alpha = int(145 * (i / (h * 0.45)) ** 1.4)
        bd.rectangle((0, int(h * 0.55) + i, w, int(h * 0.55) + i + 1), fill=(12, 24, 28, alpha))
    layer = Image.alpha_composite(layer, band)
    img = Image.alpha_composite(img, layer)

    d = ImageDraw.Draw(img)
    small = font(28)
    title_font = font(72)
    sub_font = font(34, cn=False)
    badge_font = font(30)
    d.text((64, 52), "小芽成长 · 家庭学习", font=small, fill=(255, 255, 255, 230))
    d.text((64, int(h * 0.48)), series["title"], font=title_font, fill=(255, 255, 255, 255))
    d.text((66, int(h * 0.48) + 92), series["title_en"], font=sub_font, fill=(255, 244, 214, 235))
    d.text((66, int(h * 0.48) + 140), episode["title"], font=font(32), fill=(255, 255, 255, 210))
    label = f'P{series["level"]}'
    badge_w = d.textlength(label, font=badge_font)
    d.rounded_rectangle((w - 64 - badge_w - 40, 50, w - 64, 104), radius=27, fill=(255, 255, 255, 46))
    d.text((w - 64 - badge_w - 20, 58), label, font=badge_font, fill=(255, 255, 255, 245))
    d.text((w - 64 - 260, h - 58), "自制演示内容", font=font(22), fill=(255, 255, 255, 160))
    return img


def square_cover(series: dict) -> Image.Image:
    size = (720, 720)
    img = gradient(size, series["color_a"], series["color_b"]).convert("RGBA")
    layer = Image.new("RGBA", size, (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    rng = random.Random(series["slug"] + "-audio")
    for _ in range(7):
        r = rng.randint(40, 180)
        x = rng.randint(-r, 720)
        y = rng.randint(-r, 720)
        d.ellipse((x, y, x + 2 * r, y + 2 * r), fill=rng.choice([(255, 255, 255, 32), (255, 230, 180, 26)]))
    img = Image.alpha_composite(img, layer)
    d = ImageDraw.Draw(img)
    d.text((52, 48), "小芽听听", font=font(28), fill=(255, 255, 255, 220))
    d.text((52, 292), series["title"], font=font(62), fill=(255, 255, 255, 255))
    d.text((54, 370), series["title_en"], font=font(30, cn=False), fill=(255, 244, 214, 230))
    d.text((54, 620), f'P{series["level"]} · 自制熏听内容', font=font(26), fill=(255, 255, 255, 180))
    return img


def write_wav(path: Path, notes: list[float], seconds: int, bpm: float = 92):
    sr = 22050
    total = sr * seconds
    samples = [0.0] * total
    note_len = 60.0 / bpm / 2.0
    for idx in range(int(seconds / note_len) + 1):
        freq = notes[idx % len(notes)]
        start = int(idx * note_len * sr)
        length = int(note_len * sr * 1.65)
        for n in range(length):
            pos = start + n
            if pos >= total:
                break
            t = n / sr
            env = math.exp(-3.4 * t) * min(1.0, n / 180)
            tone = (
                math.sin(2 * math.pi * freq * t) * 0.55
                + math.sin(2 * math.pi * freq * 2 * t) * 0.16
                + math.sin(2 * math.pi * freq * 0.5 * t) * 0.22
            )
            samples[pos] += tone * env * 0.22
    # A quiet pad and a soft pulse underneath.
    for n in range(total):
        t = n / sr
        pad = math.sin(2 * math.pi * notes[0] * 0.5 * t) * 0.035
        pulse = math.sin(2 * math.pi * 1.6 * t) * 0.012
        samples[n] += pad + pulse
    with wave.open(str(path), "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sr)
        frames = bytearray()
        for value in samples:
            v = max(-1.0, min(1.0, value))
            frames += struct.pack("<h", int(v * 32760))
        wf.writeframes(frames)


def run(cmd: list[str]):
    result = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if result.returncode != 0:
        print("COMMAND FAILED:", " ".join(cmd))
        print(result.stdout[-4000:])
        raise SystemExit(result.returncode)


VIDEO_SERIES = [
    {
        "slug": "sunny-garden", "title": "小芽的花园", "title_en": "Sprout Garden",
        "type": "video", "level": 3, "role": "core", "category": "自然",
        "color_a": "#2E7D5B", "color_b": "#F4B860", "desc": "跟着小芽认识花园里的颜色、声音和小生命。",
        "episodes": ["种子醒来了", "雨后的彩虹"],
    },
    {
        "slug": "little-blue-bird", "title": "蓝鸟学飞", "title_en": "Little Blue Bird",
        "type": "video", "level": 5, "role": "core", "category": "动物",
        "color_a": "#2E6F95", "color_b": "#73C7D8", "desc": "一只小鸟练习起飞，在朋友帮助下找到勇气。",
        "episodes": ["第一次张开翅膀", "风里的方向"],
    },
    {
        "slug": "market-day", "title": "热闹小集市", "title_en": "Market Day",
        "type": "video", "level": 5, "role": "expand", "category": "生活",
        "color_a": "#C65D3B", "color_b": "#F3C969", "desc": "数一数集市上的水果，学会简单的买卖表达。",
        "episodes": ["苹果和橘子", "找回小钱包"],
    },
    {
        "slug": "feelings-cloud", "title": "情绪小云朵", "title_en": "Feelings Cloud",
        "type": "video", "level": 7, "role": "core", "category": "情绪",
        "color_a": "#6C5B9E", "color_b": "#F2A6B8", "desc": "认识开心、难过和生气，并试着说出自己的感受。",
        "episodes": ["一朵灰色的云", "把心情说出来"],
    },
    {
        "slug": "ocean-friends", "title": "海洋朋友", "title_en": "Ocean Friends",
        "type": "video", "level": 7, "role": "expand", "category": "自然",
        "color_a": "#116466", "color_b": "#59C3C3", "desc": "潜入蓝色海洋，认识会发光、会唱歌的海洋朋友。",
        "episodes": ["珊瑚城早安", "鲸鱼的低音歌"],
    },
    {
        "slug": "tiny-scientist", "title": "小小科学家", "title_en": "Tiny Scientist",
        "type": "video", "level": 9, "role": "core", "category": "科学",
        "color_a": "#223A5E", "color_b": "#F3C969", "desc": "用厨房里的小实验理解沉浮、光和空气。",
        "episodes": ["谁会浮起来", "影子的秘密"],
    },
    {
        "slug": "story-train", "title": "故事小火车", "title_en": "Story Train",
        "type": "video", "level": 11, "role": "core", "category": "故事",
        "color_a": "#7A3E2F", "color_b": "#E8A87C", "desc": "每节车厢都有一个短故事，练习听懂开头、经过和结尾。",
        "episodes": ["丢失的车票", "下一站，月亮"],
    },
    {
        "slug": "world-kids", "title": "世界小朋友", "title_en": "World Kids",
        "type": "video", "level": 13, "role": "core", "category": "文化",
        "color_a": "#237A57", "color_b": "#64B5F6", "desc": "看看不同地方的孩子怎样问好、吃饭和庆祝节日。",
        "episodes": ["早安，世界", "一起过节日"],
    },
    {
        "slug": "dino-day", "title": "恐龙的一天", "title_en": "Dino Day",
        "type": "video", "level": 15, "role": "expand", "category": "自然",
        "color_a": "#40613E", "color_b": "#D99E43", "desc": "跟随一只小恐龙度过它忙碌又好笑的一天。",
        "episodes": ["早餐大作战", "午后的脚印"],
    },
    {
        "slug": "space-postcard", "title": "太空明信片", "title_en": "Space Postcard",
        "type": "video", "level": 17, "role": "core", "category": "科学",
        "color_a": "#1B1B3A", "color_b": "#8A4FFF", "desc": "从月球寄出一张明信片，认识行星和昼夜。",
        "episodes": ["月球上的脚印", "写给地球的信"],
    },
    {
        "slug": "brave-knight", "title": "勇敢小骑士", "title_en": "Brave Little Knight",
        "type": "video", "level": 19, "role": "core", "category": "故事",
        "color_a": "#2B4C7E", "color_b": "#D4AF37", "desc": "小骑士不靠魔法，用观察和合作解决城堡里的难题。",
        "episodes": ["没有龙的城堡", "桥的另一边"],
    },
    {
        "slug": "deep-sea", "title": "深海探秘", "title_en": "Deep Sea",
        "type": "video", "level": 21, "role": "expand", "category": "纪录",
        "color_a": "#021B33", "color_b": "#0D7377", "desc": "下潜到阳光照不到的地方，寻找奇特的深海生命。",
        "episodes": ["一千米之下", "会发光的居民"],
    },
]

AUDIO_SERIES = [
    {
        "slug": "rhythm-rain", "title": "雨滴节奏", "title_en": "Rhythm Rain",
        "type": "audio", "level": 3, "role": "core", "category": "儿歌",
        "color_a": "#4A7C8C", "color_b": "#A8DADC", "desc": "跟着雨滴拍手，感受快和慢、长和短。",
        "notes": [261.63, 329.63, 392.00, 523.25, 392.00, 329.63],
    },
    {
        "slug": "animal-band", "title": "动物乐队", "title_en": "Animal Band",
        "type": "audio", "level": 5, "role": "core", "category": "儿歌",
        "color_a": "#B5651D", "color_b": "#F2C14E", "desc": "听辨不同乐器的声音，认识高音和低音。",
        "notes": [293.66, 349.23, 440.00, 587.33, 440.00, 349.23],
    },
    {
        "slug": "bedtime-stars", "title": "星星晚安", "title_en": "Goodnight Stars",
        "type": "audio", "level": 5, "role": "core", "category": "睡前",
        "color_a": "#2B2D42", "color_b": "#8D99AE", "desc": "轻柔的睡前旋律，陪孩子慢慢安静下来。",
        "notes": [220.00, 261.63, 329.63, 440.00, 329.63, 261.63],
    },
    {
        "slug": "word-garden", "title": "单词花园", "title_en": "Word Garden",
        "type": "audio", "level": 7, "role": "core", "category": "熏听",
        "color_a": "#386641", "color_b": "#A7C957", "desc": "在旋律里反复听见日常高频词，适合早晨熏听。",
        "notes": [261.63, 293.66, 329.63, 392.00, 440.00, 392.00],
    },
    {
        "slug": "story-radio", "title": "故事电台", "title_en": "Story Radio",
        "type": "audio", "level": 9, "role": "core", "category": "故事",
        "color_a": "#5F0F40", "color_b": "#FB8B24", "desc": "短小的中文故事，练习听完一段完整情节。",
        "notes": [196.00, 246.94, 293.66, 392.00, 293.66, 246.94],
    },
    {
        "slug": "world-sounds", "title": "世界声音", "title_en": "World Sounds",
        "type": "audio", "level": 11, "role": "expand", "category": "文化",
        "color_a": "#1D3557", "color_b": "#457B9D", "desc": "从钟声到海浪，用耳朵旅行。",
        "notes": [174.61, 220.00, 261.63, 349.23, 261.63, 220.00],
    },
    {
        "slug": "science-radio", "title": "科学小电台", "title_en": "Science Radio",
        "type": "audio", "level": 13, "role": "core", "category": "科普",
        "color_a": "#264653", "color_b": "#2A9D8F", "desc": "每期回答一个为什么，鼓励孩子先猜再听。",
        "notes": [246.94, 311.13, 369.99, 493.88, 369.99, 311.13],
    },
    {
        "slug": "piano-clouds", "title": "云朵钢琴", "title_en": "Piano Clouds",
        "type": "audio", "level": 15, "role": "core", "category": "轻音乐",
        "color_a": "#457B9D", "color_b": "#A8DADC", "desc": "没有歌词的钢琴旋律，适合画画和安静玩耍。",
        "notes": [261.63, 329.63, 392.00, 493.88, 523.25, 392.00],
    },
]


def ensure_dirs():
    for directory in (VIDEO_DIR, AUDIO_DIR, COVER_DIR, AUDIO_COVER_DIR, RAW_DIR):
        directory.mkdir(parents=True, exist_ok=True)


def build_manifest():
    manifest = {"videos": [], "audios": []}
    for series in VIDEO_SERIES:
        cover = COVER_DIR / f'{series["slug"]}.png'
        full_poster = RAW_DIR / f'{series["slug"]}-poster.png'
        base_img = None
        episodes = []
        for idx, episode_title in enumerate(series["episodes"], start=1):
            slug = f'{series["slug"]}-{idx}'
            ep = {"slug": slug, "title": f"第{idx}集 {episode_title}", "episode_no": idx}
            if base_img is None:
                base_img = poster(series, {"slug": slug, "title": ep["title"]})
                base_img.save(full_poster)
                cover_img = base_img.resize((720, 405), Image.LANCZOS)
                cover_img.save(cover, quality=92)
            # Reuse the series poster with a different episode caption by redrawing.
            img = poster(series, {"slug": slug, "title": ep["title"]})
            ep_poster = RAW_DIR / f"{slug}-poster.png"
            img.save(ep_poster)
            wav = RAW_DIR / f"{slug}.wav"
            notes = series.get("notes", [261.63, 329.63, 392.00, 523.25])
            write_wav(wav, notes, VIDEO_SECONDS, bpm=86 + idx * 4)
            video = VIDEO_DIR / f"{slug}.mp4"
            fade_out = VIDEO_SECONDS - 2
            vf = (
                f"scale=1344:756,zoompan=z='min(zoom+0.00045,1.12)':"
                f"x='iw/2-(iw/zoom/2)':y='ih/2-(ih/zoom/2)':d={VIDEO_SECONDS * FPS}:s=1280x720:fps={FPS},"
                f"fade=t=in:st=0:d=1,fade=t=out:st={fade_out}:d=2,format=yuv420p"
            )
            run([
                FFMPEG, "-y", "-loop", "1", "-i", str(ep_poster), "-i", str(wav),
                "-filter_complex", f"[0:v]{vf}[v];[1:a]volume=0.30,afade=t=in:st=0:d=1,afade=t=out:st={fade_out}:d=2[a]",
                "-map", "[v]", "-map", "[a]", "-t", str(VIDEO_SECONDS),
                "-c:v", "libx264", "-preset", "veryfast", "-crf", "23",
                "-c:a", "aac", "-b:a", "96k", "-movflags", "+faststart", str(video),
            ])
            ep["duration_sec"] = VIDEO_SECONDS
            ep["media"] = f"videos/{slug}.mp4"
            episodes.append(ep)
        manifest["videos"].append({
            "slug": series["slug"], "title": series["title"], "title_en": series["title_en"],
            "type": "video", "level": series["level"], "role": series["role"],
            "category": series["category"], "description": series["desc"],
            "cover": f'covers/{series["slug"]}.png', "language": "zh",
            "episodes": episodes,
        })
    for series in AUDIO_SERIES:
        cover = AUDIO_COVER_DIR / f'{series["slug"]}.png'
        square_cover(series).save(cover)
        wav = RAW_DIR / f'{series["slug"]}.wav'
        write_wav(wav, series["notes"], AUDIO_SECONDS, bpm=74)
        episodes = []
        for idx in (1, 2, 3):
            slug = f'{series["slug"]}-{idx}'
            audio = AUDIO_DIR / f"{slug}.mp3"
            run([
                FFMPEG, "-y", "-i", str(wav), "-af",
                f"volume=0.85,atrim=0:{AUDIO_SECONDS},afade=t=in:st=0:d=2,afade=t=out:st={AUDIO_SECONDS-3}:d=3",
                "-c:a", "libmp3lame", "-b:a", "128k", str(audio),
            ])
            episodes.append({
                "slug": slug, "title": f"第{idx}首 {series['title']} {idx}", "episode_no": idx,
                "duration_sec": AUDIO_SECONDS, "media": f"audio/{slug}.mp3",
            })
        manifest["audios"].append({
            "slug": series["slug"], "title": series["title"], "title_en": series["title_en"],
            "type": "audio", "level": series["level"], "role": series["role"],
            "category": series["category"], "description": series["desc"],
            "cover": f'audio-covers/{series["slug"]}.png', "language": "zh",
            "episodes": episodes,
        })
    (SERVER / "data" / "content-manifest.json").write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2), encoding="utf-8"
    )
    print(f'manifest: {len(manifest["videos"])} video series, {len(manifest["audios"])} audio series')


def main():
    ensure_dirs()
    build_manifest()


if __name__ == "__main__":
    main()
