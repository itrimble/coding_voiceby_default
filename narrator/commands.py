"""User-facing `voice` commands that only read state: status, voices, try. Split out of voice.py."""
import json

import player


def cmd_status():
    cfg = player.load_config()
    print("narration:", "MUTED" if player.is_muted(cfg) else "on")
    print("voice:", cfg["voice"]["voice"], "speed", cfg["voice"]["speed"], "volume", cfg["voice"]["volume"])
    try:
        import urllib.request
        with urllib.request.urlopen(cfg["voice"]["server"] + "/v1/models", timeout=2) as r:
            print("kokoro server:", "up" if r.status == 200 else r.status, cfg["voice"]["server"])
    except OSError as exc:
        print("kokoro server: DOWN", cfg["voice"]["server"], f"({exc})")
    if cfg["relay"].get("url"):
        print("relay:", cfg["relay"]["url"])
    try:
        with open(player.LOG, encoding="utf-8") as fh:
            lines = fh.readlines()[-5:]
        print("recent:")
        for line in lines:
            print("  " + line.rstrip()[:200])
    except FileNotFoundError:
        print("recent: (nothing spoken yet)")
    return 0


ACCENTS = {"a": "American English", "b": "British English", "e": "Spanish", "f": "French", "h": "Hindi",
           "i": "Italian", "j": "Japanese", "p": "Brazilian Portuguese", "z": "Mandarin Chinese"}


def cmd_voices(json_out=False):
    import urllib.parse
    import urllib.request
    cfg = player.load_config()
    url = f"{cfg['voice']['server']}/v1/audio/voices?model={urllib.parse.quote(cfg['voice']['model'])}"
    try:
        with urllib.request.urlopen(url, timeout=10) as r:
            names = [v["id"] for v in json.load(r).get("data", [])]
    except (OSError, ValueError) as exc:
        print(f"Could not reach the voice server ({exc}). Is it running? Try: voice status")
        return 1
    if json_out:
        import appstate
        print(appstate.voices_json(names, cfg["voice"]["voice"]))
        return 0
    groups = {}
    for name in names:
        groups.setdefault(name[:1], []).append(name)
    for key, members in groups.items():
        print(f"{ACCENTS.get(key, key)}:")
        print("  " + "  ".join(members))
    print(f"\nNow using: {cfg['voice']['voice']}. Second letter: f = female, m = male.")
    print("Hear one: voice try bf_emma    Keep one: set voice = \"...\" in ~/.voice-stack/config.toml")
    print("Voices outside American English also need lang_code set to their first letter.")
    return 0


def cmd_try(name):
    cfg = player.load_config()
    cfg["voice"]["voice"] = name
    if name[:1] in ACCENTS:
        cfg["voice"]["lang_code"] = name[:1]
    player.speak_now(f"Test only. This is the voice called {name.replace('_', ' ')}.", cfg, source="try")
    return 0
