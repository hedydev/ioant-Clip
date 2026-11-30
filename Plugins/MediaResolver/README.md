# Optional ADS-derived Media Resolver

Standalone process, no linking to Clip, no import of ADS or access to ADS databases. Not included in Xcode targets, application bundles, or ILS archives. Source reference: ADS `8a62066fcb7e2c489f79b2db74c63b9e3ac1ab07`, public canonical identity, yt-dlp format inspection, error classification and macOS system proxy conventions from social_video.py, youtube_formats.py and social_download.py. The plugin has its own manifest, lock, and contract.

Run with a separately provisioned Python environment:

    printf '%s' '{"version":1,"action":"capabilities"}' | /path/to/python resolver.py
    printf '%s' '{"version":1,"action":"inspect","sourceURL":"https://www.youtube.com/watch?v=dQw4w9WgXcQ"}' | /path/to/python resolver.py

One JSON request on stdin, one JSON reply on stdout. `inspect` yields exact video identity, observed format heights and audio availability without signed URLs. `resolve` is explicit, returns only a native-compatible muxed HTTPS candidate when available, with transient URL; never persist or log the reply. A candidate is not proof of playback. Separate DASH tracks require a later adapter. No media download, login reuse, DRM bypass, credentials, or background service. No arbitrary page input, no browser scraping. No iOS helper executable.

Optional dependency: create a dedicated venv and install the hash-pinned requirements.lock; do not change ADS's environment. The initial live acceptance may use the existing ADS interpreter read-only to isolate extraction behavior without installing anything. Production integration, download/export, native playback validation, third-party licensing and packaging review are not done. No automated plugin discovery/execution from captured HTML.
