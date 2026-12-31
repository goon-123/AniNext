#!/usr/bin/env python3
"""Writes the app source that Feather and similar installers read:
app-source.py <output file>

It lists the newest public releases, so a new release needs no change here.
The format is AltStore's; Feather reads it in AltSourceKit's ASRepository.swift.
"""
import json
import os
import re
import sys
import urllib.request

BUNDLE = "com.animecompanion.ios"
MIN_OS = "17.0"
TINT = "f8c8a4"
SCREENS = ["home", "explore-anime", "explore-manga", "library", "anime-page", "series", "reader"]
KEEP = 5


def fetch(repo):
    headers = {"Accept": "application/vnd.github+json", "User-Agent": "AniNext-website"}
    token = os.environ.get("GH_TOKEN")
    if token:
        headers["Authorization"] = "Bearer " + token
    request = urllib.request.Request(f"https://api.github.com/repos/{repo}/releases?per_page=30", headers=headers)
    with urllib.request.urlopen(request, timeout=30) as answer:
        return json.load(answer)


def notes(body):
    """What is new, as plain text: the installers show no Markdown."""
    found = re.search(r"^## New (?:since|in)[^\n]*\n(.*?)(?=^## |^<details>|\Z)", (body or "").replace("\r\n", "\n"), re.S | re.M)
    if not found:
        return None
    text = re.sub(r"!?\[([^\]]*)\]\([^)]*\)", r"\1", found.group(1))
    text = re.sub(r"[*`]{1,2}([^*`]+)[*`]{1,2}", r"\1", text)
    text = re.sub(r"^[-*] ", "• ", text, flags=re.M)
    return re.sub(r"\n{3,}", "\n\n", text).strip() or None


def versions(releases):
    found = []
    for release in releases:
        tag = re.fullmatch(r"v(\d+(?:\.\d+)+)", release["tag_name"])
        if release["draft"] or release["prerelease"] or not tag:
            continue
        version = tag.group(1)
        for asset in release["assets"]:
            name = re.fullmatch(rf"AniNext-{re.escape(version)}-build(\d+)-unsigned\.ipa", asset["name"])
            if not name:
                continue
            entry = {"version": version, "buildVersion": name.group(1), "date": release["published_at"], "size": asset["size"],
                     "downloadURL": asset["browser_download_url"], "minOSVersion": MIN_OS}
            text = notes(release.get("body"))
            if text:
                entry["localizedDescription"] = text
            found.append(entry)
    # Installers take the first one as the current version.
    found.sort(key=lambda entry: ([int(part) for part in entry["version"].split(".")], int(entry["buildVersion"])), reverse=True)
    return found[:KEEP]


def source(repo, releases):
    owner, name = repo.split("/")
    site = f"https://{owner}.github.io/{name}/"
    listed = versions(releases)
    if not listed:
        raise SystemExit("No public release has an IPA")
    newest = listed[0]
    app = {
        "name": "AniNext", "bundleIdentifier": BUNDLE, "developerName": owner,
        "subtitle": "Your anime. Your manga. One home.",
        "localizedDescription": "Discover, track, watch and read anime, manga and novels on iPhone and iPad. Tracks with AniList and MangaBaka, "
                                "and reads from the sources you add. AniNext hosts no anime or manga.\n\nAn early community release, in English and Spanish.",
        "iconURL": site + "icon-512.png", "tintColor": TINT, "category": "entertainment",
        "screenshotURLs": [f"{site}screens/{screen}-0.62.jpg" for screen in SCREENS],
        "versions": listed, "appPermissions": {"entitlements": [], "privacy": {}},
        # Older installers read the current version from here.
        "version": newest["version"], "versionDate": newest["date"], "size": newest["size"], "downloadURL": newest["downloadURL"],
    }
    if "localizedDescription" in newest:
        app["versionDescription"] = newest["localizedDescription"]
    return {
        "name": "AniNext", "identifier": BUNDLE + ".source", "subtitle": "Anime, manga and novels in one app",
        "description": "Every public release of AniNext.", "iconURL": site + "icon-512.png", "website": site, "tintColor": TINT,
        "featuredApps": [BUNDLE], "apps": [app], "news": [],
    }


if __name__ == "__main__":
    repository = os.environ.get("GITHUB_REPOSITORY") or "goon-123/AniNext"
    made = source(repository, fetch(repository))
    with open(sys.argv[1], "w", encoding="utf-8") as file:
        json.dump(made, file, ensure_ascii=False, indent=2)
        file.write("\n")
    print("App source:", ", ".join(entry["version"] for entry in made["apps"][0]["versions"]))
