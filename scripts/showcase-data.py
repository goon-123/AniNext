#!/usr/bin/env python3
"""Collects real titles for ShowcaseUITests: what the made-up account watches and
reads, from AniList's and MangaBaka's public catalogs. Run by
`check-simulator.sh` on the Mac that films the app. No account, no manga website.

The pages in the reader are from Pepper&Carrot by David Revoy (CC BY 4.0), which
may be shown in public as long as it is credited.

    showcase-data.py <folder>
"""
import json
import pathlib
import re
import shutil
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

AGENT = "app-screenshots/1.0"
UNSUITABLE = {"ecchi", "hentai", "smut", "adult", "mature", "erotica"}
CARD = """id idMal title { romaji english userPreferred } synonyms coverImage { extraLarge large medium color } bannerImage
episodes duration format status season seasonYear averageScore genres isAdult nextAiringEpisode { airingAt episode } description(asHtml: false)
studios(isMain: true) { nodes { id name } }"""


def fetch(url, body=None, limit=40_000_000):
    headers = {"User-Agent": AGENT, "Accept": "*/*"}
    data = None
    if body is not None:
        data = json.dumps(body).encode()
        headers["Content-Type"] = headers["Accept"] = "application/json"
    for attempt in range(4):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, data=data, headers=headers), timeout=30) as response:
                return response.read(limit)
        except urllib.error.HTTPError as error:
            if error.code not in (429, 500, 502, 503, 504) or attempt == 3:
                raise
        except (urllib.error.URLError, TimeoutError):
            if attempt == 3:
                raise
        time.sleep(8 * (attempt + 1))


def genres(record):
    return {str(item.get("name") if isinstance(item, dict) else item).lower() for item in record.get("genres") or []}


def anime(count, **filters):
    """Titles with a picture and a banner, the most popular first."""
    asked = ", ".join(f"{key}: {value}" for key, value in filters.items())
    query = f'query {{ Page(perPage: 40) {{ media(type: ANIME, isAdult: false, genre_not_in: ["Ecchi", "Hentai"], {asked}) {{ {CARD} }} }} }}'
    media = json.loads(fetch("https://graphql.anilist.co", {"query": query}))["data"]["Page"]["media"]
    time.sleep(1)
    return [item for item in media if item["bannerImage"] and item["title"]["english"]][:count]


def written(kind, count):
    """Popular, safe MangaBaka series of one type."""
    result = []
    for page in range(1, 5):
        query = urllib.parse.urlencode([("content_rating", "safe"), ("type", kind), ("limit", "24"), ("page", page), ("sort_by", "popularity_asc")])
        data = json.loads(fetch("https://api.mangabaka.org/v2/series/search?" + query))["data"]
        time.sleep(0.5)
        for item in data:
            item = item.get("series") if isinstance(item.get("series"), dict) else item
            if item.get("content_rating") == "safe" and not genres(item) & UNSUITABLE and picture(item.get("cover")):
                result.append(item)
        if len(result) >= count or not data:
            break
    return result[:count]


def picture(cover):
    """The sharpest address in a MangaBaka cover record."""
    if isinstance(cover, str):
        return cover if cover.startswith("https://") else None
    if isinstance(cover, dict):
        for key in ("x350", "x3", "x2", "x1", "url", "x250", "x150", "raw", "default"):
            found = picture(cover.get(key))
            if found:
                return found
    return None


def comic():
    """Cover and pages of the first Pepper&Carrot episode that answers."""
    root = "https://www.peppercarrot.com/0_sources/"
    for folder, number, pages in (("ep06_The-Potion-Contest", "06", 8), ("ep08_Pepper-s-Birthday-Party", "08", 7), ("ep03_The-secret-ingredients", "03", 5)):
        base = f"{root}{folder}/low-res/en_Pepper-and-Carrot_by-David-Revoy_E{number}"
        try:
            found = [fetch(f"{base}P{page:02d}.jpg") for page in range(1, pages)]
            return fetch(base + ".jpg"), found
        except (urllib.error.URLError, TimeoutError) as error:
            print("Pepper&Carrot", folder, error, flush=True)
    raise SystemExit("No Pepper&Carrot episode could be read")


def korean():
    """Pages of the same comic in Korean, which AniNext translates in its own reader."""
    root = "https://www.peppercarrot.com/0_sources/"
    for folder, number, pages in (("ep06_The-Potion-Contest", "06", 8), ("ep08_Pepper-s-Birthday-Party", "08", 7), ("ep03_The-secret-ingredients", "03", 5)):
        try:
            return [fetch(f"{root}{folder}/low-res/kr_Pepper-and-Carrot_by-David-Revoy_E{number}P{page:02d}.jpg") for page in range(1, pages)]
        except (urllib.error.URLError, TimeoutError) as error:
            print("Pepper&Carrot in Korean", folder, error, flush=True)
    return []


def library():
    now = int(time.time())
    records = []

    def add(item, status, progress, score=0):
        records.append({"id": item["id"], "mediaId": item["id"], "status": status, "progress": progress, "score": score,
                        "updatedAt": now - len(records) * 5_400, "media": item})

    airing = [item for item in anime(30, status="RELEASING", sort="[TRENDING_DESC, POPULARITY_DESC]") if item["nextAiringEpisode"] and item["nextAiringEpisode"]["episode"] > 2]
    for index, item in enumerate(airing[:9]):
        out = item["nextAiringEpisode"]["episode"] - 1
        add(item, "CURRENT", max(out - [0, 1, 0, 2, 0, 0, 3, 1, 0][index], 1))
    # A long show, for the grid of episode numbers.
    for item in anime(1, id=21):
        latest = (item["nextAiringEpisode"] or {}).get("episode", 1_150) - 1
        found = next((record for record in records if record["mediaId"] == item["id"]), None)
        if found:
            found["progress"] = max(latest - 6, 1)
        else:
            add(item, "CURRENT", max(latest - 6, 1))
    known = {item["mediaId"] for item in records}
    finished = [item for item in anime(40, status="FINISHED", sort="POPULARITY_DESC") if item["id"] not in known]
    for index, item in enumerate(finished[:14]):
        total = item["episodes"] or 12
        if index in (3, 8):
            add(item, "CURRENT", max(total // 2, 1))
        elif index == 6:
            add(item, "PAUSED", max(total // 3, 1))
        else:
            add(item, "COMPLETED", total, 8 + index % 5 * 0.5)
    for item in anime(5, status="NOT_YET_RELEASED", sort="POPULARITY_DESC"):
        add(item, "PLANNING", 0)
    return records


def name(record):
    """A series' English title, the way AniNext picks it."""
    titles = record.get("titles") or []
    for language in ("en", "ja-Latn", "ko-Latn"):
        found = [item for item in titles if item.get("language") == language and item.get("title")]
        if found:
            return sorted(found, key=lambda item: not (item.get("is_primary") or item.get("primary") or "official" in (item.get("traits") or [])))[0]["title"]
    return record.get("title") or (titles[0].get("title") if titles else "")


def other_name(record):
    """The romanized title, when it isn't the one `name` picked."""
    for item in record.get("titles") or []:
        if item.get("language") in ("ja-Latn", "ko-Latn") and item.get("title") and item["title"].lower() != name(record).lower():
            return item["title"]
    return ""


def words(record, key):
    return ", ".join(str(item.get("name") if isinstance(item, dict) else item).replace("_", " ").title() for item in record.get(key) or [])


def main():
    folder = pathlib.Path(sys.argv[1])
    shutil.rmtree(folder, ignore_errors=True)
    for part in ("local", "page", "page-ko", "answers"):
        (folder / part).mkdir(parents=True)
    watching = library()
    manga, manhwa, novels = written("manga", 40), written("manhwa", 20), written("novel", 12)
    print("Watching:", [item["media"]["title"]["english"] for item in watching], flush=True)
    for kind, found in (("Manga", manga), ("Manhwa", manhwa), ("Novels", novels)):
        print(kind + ":", [name(item) for item in found], flush=True)

    listed = [manga[0], manhwa[0], manga[1], manga[2], novels[0], manhwa[1], manga[3], manga[4], novels[1], manhwa[2], manga[5], manga[6], novels[2], manhwa[3]]
    states = ["reading"] * 7 + ["completed"] * 3 + ["plan_to_read"] * 3 + ["paused"]
    reading = []
    for index, (item, state) in enumerate(zip(listed, states)):
        total = int(float(item.get("total_chapters") or 0)) or 120
        reading.append({"series_id": item["id"], "series": item, "state": state, "rating": 90 if state == "completed" else None,
                        "progress_chapter": total if state == "completed" else 0 if state == "plan_to_read" else max(total * (index % 4 + 2) // 7, 3),
                        "updated_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() - index * 9_000))})

    saved = [listed[0], listed[1], manga[7], None, manga[8], manhwa[4], manga[9], manga[10], manhwa[5], manga[11], manga[12], manhwa[6], manga[13], manga[14]]
    cover, pages = comic()
    local = []
    for index, item in enumerate(saved):
        if item is None:
            local.append({"title": "Pepper&Carrot", "author": "David Revoy", "genre": "Comedy, Fantasy, Adventure", "status": 1,
                          "description": "A young witch, her cat, and potions that rarely do what they should. A free webcomic by David Revoy, licensed CC BY 4.0."})
            data = cover
        else:
            local.append({"title": name(item), "other": other_name(item), "author": words(item, "authors"), "genre": words(item, "genres"), "status": 2 if item.get("status") == "completed" else 1,
                          "description": re.sub(r"<[^>]+>", "", item.get("description") or "")})
            data = fetch(picture(item["cover"]))
        (folder / "local" / f"{index}.img").write_bytes(data)
    for index, data in enumerate(pages):
        (folder / "page" / f"{index}.img").write_bytes(data)
    translatable = korean()
    for index, data in enumerate(translatable):
        (folder / "page-ko" / f"{index}.img").write_bytes(data)

    series = {str(item["id"]): item for item in manga + manhwa + novels}
    suggested = [item["id"] for item in manga[15:27] + manhwa[7:13]]
    (folder / "showcase.json").write_text(json.dumps({
        "library": watching, "reading": reading, "series": series, "recommendations": suggested, "local": local, "pages": len(pages), "koreanPages": len(translatable),
        "linked": [listed[0]["id"], listed[1]["id"], manga[7]["id"]]}))
    print("Showcase is ready:", len(watching), "anime,", len(series), "series,", len(pages), "pages", flush=True)


if __name__ == "__main__":
    main()
