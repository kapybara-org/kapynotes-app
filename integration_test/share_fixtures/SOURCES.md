# Share fixtures

What integration_test/phone_share_test.dart shares with Kapy Notes from
"another app". All four were made with ffmpeg's own test sources, so they
carry no one's picture or voice:

- beach.jpg: `ffmpeg -f lavfi -i testsrc2=size=640x480:rate=1 -frames:v 1 -q:v 6`
- market.jpg: `ffmpeg -f lavfi -i smptebars=size=640x480 -frames:v 1 -q:v 6`
- walk.mp4: 2 seconds of `testsrc=size=320x240:rate=15` with a 440 Hz tone, H.264 and AAC
- memo.m4a: 2 seconds of a 660 Hz tone, AAC
