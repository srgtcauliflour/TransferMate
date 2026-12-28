# TransferMate 0.3.1

Transfer files between offline iPhones using text, QR or a looping CauliGlyph colour display. No server, network connection, pairing or account is involved. The complete code or sequence carries the data. It is not encrypted. Only share with people who should have a copy.

## Send and receive

1. Tap **Choose file for TransferMate 0.3+** if the receiver has this version or newer. For unknown or older receivers use **Choose file for older versions**. Pick a file already on your iPhone.
2. For a visual transfer, tap **Show CauliGlyph** and point the receiving iPhone’s **Scan QR or CauliGlyph** at the whole square. Keep all four corner markers in view and centre the display. Start at any point. Leave it running until the receiver finishes, even if it takes several loops. You can pause a frame to hold it still.
3. For text, copy or save the full code. On the receiver use **Restore from code** or **Open a text file**. A standard QR is also available for short codes. The scanner accepts both formats.
4. Once the receiver verifies the file, tap **Save to Files** before **Done**. Select On My iPhone for local storage. External share targets and cloud file providers may require connectivity.

Camera access is only requested on scanning. Frames stay in memory. There is no microphone or Photos permission. Cancelling a scan clears its partial assembly. Keep the app open. Provide free space for temporary output, the exported copy and any Files provider staging. Temporary output is cleared on Done, cancellation, failure or next launch.

### File selection on iPhone

The picker imports one temporary copy. Allow free space for that copy, especially with large files. Wait for **Creating code** and the filename, then **Code ready**. If a provider cannot deliver a file, try a fully downloaded file under **On My iPhone**. As a second send path, close the picker and use **Files → Share → TransferMate** while TransferMate is on its home screen. This sends the selected file to a 0.3+ receiver. To restore a text code instead, choose **Open a text file** inside TransferMate. The app does not request access to an entire folder.

## What fits

| Path | Limit or behaviour |
| --- | --- |
| CauliCore candidate | TC1 up to 4 MiB. TC2 uses independent 1 MiB chunks above 4 MiB through 64 GiB. Only a shorter complete code wins. |
| Larger input | Above 64 GiB, for older receivers, or when temporary storage is tight, stream directly through TM2. |
| Standard QR | 800 characters or fewer |
| SMS indicator | 160 GSM-7 characters, including the code prefix |
| Copy, paste and system text share | 262,144 characters. Open or save a plain text file above that size. |
| CauliGlyph | Up to 16 MiB + 48 bytes including the TG1 envelope. Each eight-colour CC1 frame carries up to 2,260 bytes. Playback holds each frame for at least 250 ms. |

For multi-frame sends the player includes a CP1 repair frame per five data frames, rounded up, within each group of up to 80. For example, any 80 distinct frames of a full 96-frame group suffice. The receiver can finish without waiting for the repairs if it captures all the data. Single frames stay static.

For a 1 MiB incompressible file, allow roughly 465 data and 93 repair frames, at least 139 seconds per loop. Missed frames can take additional loops. Actual speed depends on the phones, focus, brightness and camera angle. Already-compressed data generally expands by about 25% as TM2 text. Visual transfer removes the Base85 overhead. No short checksum can replace the missing bytes.

The app budgets four times the original size plus 16 MiB of free space for comparing codes. With less space it keeps the streaming TM2 path. Wrapped codes need about twice their original size in free storage to restore. Leave additional room for export. The 64 GiB trial ceiling is a policy limit. The native Linux test verified 4 GiB + 17 bytes of highly regular data. Most videos and archives will still exceed the optical limit.

### Try an old code

The following TM1 example restores hello.txt containing “Beam me up, Scotty!” followed by a newline.

    TM1.FAloZWxsby50eHQAQmVhbSBtZSB1cCwgU2NvdHR5IQqhzfUUDJqiSbm5xuoBo0Zw

## Dependencies and updates

[CauliCore](https://github.com/srgtcauliflour/CauliCore/commit/4747cab38df59d55b105393f8b9abdbbfb684f71) supplies the native FC1 library and TC1/TC2 adapter. [CauliGlyph](https://github.com/srgtcauliflour/CauliGlyph/commit/ea2b571387119adbd09806eb29983f2643ec0eba) supplies CC1 generation, CP1 repair and image recovery. The initial revisions are from the two active development branches. See [Dependencies.json](Dependencies.json) for the current pins and SHA-256 checksums. Vendor contains only the upstream sources that we use. Builds check the files locally and never fetch moving branches.

To upgrade one library, run one of the following from a clean checkout. Replace REF with a release tag, branch or full commit ID.

~~~sh
python3 Scripts/dependencies.py update CauliCore REF
python3 Scripts/dependencies.py update CauliGlyph REF
~~~

The updater fetches the chosen Git revision, stages all required source bytes before writing, updates the selected folder and lockfile, and prints the resolved commits. Review changes, run the tests and commit Vendor and Dependencies.json together. Revert that commit to roll back. If upstream changes its API, file layout or JS syntax, review Scripts/sources.sh, Scripts/dependencies.py, Codec/Transfer.c and App/GlyphBridge.js. Keep the wire format stable and test saved codes before shipping.

## Build and test

[GitHub Actions](https://github.com/srgtcauliflour/TransferMate/actions/workflows/ipa.yml) checks pinned files, tests the codecs, builds the unsigned arm64 IPA and runs the app in an iPhone simulator before publishing TransferMate-unsigned. Manual runs let you choose the Apple silicon or Intel Mac pool. Both target the same iPhone architecture. Extract the artifact ZIP once and sign the IPA with your own signing tool and profile. The device build targets iOS 12.0. Simulator coverage uses a newer iOS runtime.

On a Mac with Xcode 16.4 or 26.6, Python 3 and Node 20 or later, run the following commands.

~~~sh
bash Scripts/test.sh
bash Scripts/build.sh
bash Scripts/smoke.sh
~~~

The first command also runs on Linux with OpenSSL and zlib development headers. Apple Compression LZMA is Apple-only. The simulator restores the TM1 example, checks QR generation, creates TC1, TC2 and TM2 outputs, displays their data through JavaScriptCore, feeds rendered pixel buffers back in reverse order with duplicates and a missing data frame, and checks exact bytes and filenames. A real two-phone acceptance test is separate. Test in aeroplane mode with Wi-Fi and Bluetooth disabled, verify QR and colour capture, cover the camera briefly during a loop, then compare the exported file with the source.

## Format boundaries

- TM1 remains readable. TM2 uses unpadded Base85, a filename and size, 1 MiB blocks with raw, repeated, fill, zlib or LZMA data, and a truncated SHA-256 integrity check.
- TC1 carries the original size followed by TM2 wrapping one standalone FC1 packet. TC2 uses 16 size digits and wraps a stream of length-prefixed FC1 records. The receiver verifies both layers before export. Native reference-assisted modes and experimental DX formats are excluded. A user sending a .ccore file receives that exact file back.
- TG1 is the application payload for CauliGlyph. ASCII TG1 is followed by a mode byte (0 for TM2, 1 for TC1 or 2 for TC2), zero, eight or sixteen lowercase ASCII hexadecimal size digits respectively, and the binary TM2 body. This removes Base85 without weakening the existing checks. The receiver rebuilds the canonical text and goes through the same validation as an imported code.
- The bundled JS runs locally in JavaScriptCore. CauliGlyph groups CC1 and CP1 frames by size, depth and 16-byte transfer ID, ignores duplicates, recovers missing frames and rejects conflicts. The native receiver checks the first 16 bytes of SHA-256 over the completed packet. Only TransferMate TG1 payloads are interpreted by the app. Arbitrary optical lab data is not an app file.
