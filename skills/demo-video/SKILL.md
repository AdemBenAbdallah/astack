---
name: demo-video
description: Record an MP4 demo of a web app feature (the real running app, with captions and highlighted clicks) for a PR, a client or a changelog. Use when the user asks for a demo video, screen recording or walkthrough of a feature.
argument-hint: <feature and what the video should show>
---

# demo-video

Record an MP4 demo of this feature in the running app, as long as the feature needs: $ARGUMENTS

- Drive the real app with Puppeteer (system Chrome is fine), record with `page.screencast()`, convert to H.264 MP4 with ffmpeg.
- Work only in `.demo/` at the project root and add it to `.git/info/exclude`. Never edit app code, never commit videos.
- If the app is not running, start it yourself (and anything it needs, like the database), and stop what you started when done.
- Log in by setting the session cookie or token directly (read the auth code), not through the login form. Prepare data through the API or DB, safe to run twice.
- Learn pages from DOM text, not screenshots; look at a screenshot only when a step fails. Get a clean dry run before recording.
- Make it easy to follow for a non-technical viewer: inject [overlay.js](overlay.js) for captions, title cards, highlight-then-click and visible typing. Pause long enough on each result to read it. One plain sentence per caption about what is on screen.
- Report the video path, its length and one line per scene.

## Be fast (aim for about 10 minutes)

- **Reuse before you build.** If the project already has a demo kit, a demo database copy, demo servers or scripts from an earlier video (check the README, the agent memory and `.demo/`), use them. Do not build a new sealed setup when one exists. When you are done, stop the servers you started but keep the demo data and setup for next time.
- **Record one scene at a time.** Give each scene its own `page.screencast()` file and its own MP4, then join them with ffmpeg's concat demuxer (`-c copy`). When a scene fails, fix it and re-record only that scene. Never record the whole video again for one broken click. Write each scene so it can start alone (a setup step opens its first page) instead of depending on the scene before it.
- **Fix the speed per scene.** Chrome's screencast can come out longer than real time on long takes. Time each scene with a real clock; if the video is more than 3% longer, apply `setpts=PTS*<real/video>` when converting.
- **Convert right away and fast.** Convert each scene as soon as it ends, with `-preset veryfast`. Run the recording in the background and wait for it. Do not put a whole recording plus conversion under a short `timeout`; a cut-off conversion means doing it again.
- **Dry-run only what is new.** Dry-run the scenes you changed, not the whole script, and do not re-check screens that already passed.
- **One heavy job at a time.** Do not record while tests, builds or another recording are running; running out of memory kills the servers mid-take.
- **Check the result cheaply.** Look at a few frames (`ffmpeg -ss <t> -frames:v 1`) and run `blackdetect` instead of watching the whole video.
- **Is a video needed?** For a small UI change, say that a screenshot answers it in seconds and offer the video instead of recording it.
