# TransferMate

An offline iPhone file ↔ text converter. Both phones can stay in aeroplane mode with Wi-Fi and Bluetooth switched off. No backend, lookup table, pairing, network entitlement, camera permission or account.

## Using it

1. Tap **Choose a file** and select a file already stored on your phone.
2. Copy the complete text, show the QR image if offered, or **Save text to Files**. The output is case-sensitive. Anyone with it can rebuild the original. It is **not encrypted**.
3. On the receiving iPhone, enter the code and tap **Restore from code**, or select the complete plain text with **Open a text file**. When the checksum matches, tap **Save to Files** before tapping **Done**.

A QR reader outside the app can copy the text. You can also hand-copy it. To keep everything offline, use On My iPhone for Files and avoid external sharing services. Choosing a cloud-only file or sending via a third-party share sheet may require connectivity. No transfer channel is built into the codec.

### Try it without a sender

Paste this self-contained code. It restores a 20-byte file named hello.txt containing “Beam me up, Scotty!” followed by a newline.

    TM1.FAloZWxsby50eHQAQmVhbSBtZSB1cCwgU2NvdHR5IQqhzfUUDJqiSbm5xuoBo0Zw

### Size and limits

Lossless conversion needs enough text to distinguish every possible input. A checksum by itself cannot reconstruct an arbitrary file. Files with long runs or repeated blocks can become very short. Expect most existing archives, compressed photos and videos to grow by roughly one third. The entire code must reach the receiver.

| Test input | Characters |
| --- | ---: |
| note.txt, 63 pseudorandom bytes | 124 |
| zero.bin, 100 MiB of zeros | 48 |
| random.bin, 10 MiB of pseudorandom data | 13,981,072 |

The app reports whether the code alone fits 160 standard GSM-7 characters. A QR image is offered up to 800 characters. Copy, share and paste are limited to 262,144 characters. Larger codes use plain text files with bounded memory. Keep the app foregrounded. Allow space for the temporary output, the copy being saved and any staging your Files provider needs. The app removes its temporary working directory on Done, cancellation, failure or next launch. It never removes your chosen original. Copied text stays on the local pasteboard until replaced or cleared by iOS.

## Build and sign

[GitHub Actions](https://github.com/srgtcauliflour/TransferMate/actions/workflows/ipa.yml) runs the codec tests and builds an unsigned arm64 IPA. Download TransferMate-unsigned, unzip the outer artifact once, then sign the IPA using your own iOS signing tool and provisioning profile. The signing tool must support the target OS. The binary targets iOS 12.0 and later. Test on your devices before relying on it.

On a Mac with Xcode 16.4 selected, run **bash Scripts/build.sh**. The build uses the SDK directly. No generated Xcode project or package installation is needed.

To test the codec on macOS, run

    cc -O2 -ICodec Tests/codec_test.c Codec/TMCodec.c -lz -o /tmp/tm-tests && /tmp/tm-tests

On Linux, install zlib and OpenSSL development headers and add -lcrypto to that command.

## TM1 format

The prefix TM1. precedes a single unpadded Base64url stream. Spaces, CR, LF and tabs are ignored. A leading UTF-8 BOM is tolerated. All variable integers use minimal unsigned LEB128 limited to 63 bits.

* The header stores byte length, UTF-8 filename length, then the filename bytes. A filename must be a single safe path component.
* Each logical block holds up to 1 MiB, with a short final block. Tag 0 precedes raw bytes. Tag 1 precedes a count of copies of the previous block, truncating only at end of file. Tag 2 precedes one byte repeated to fill the block. Other tags equal 3 plus the length of a zlib stream that follows.
* The last 16 bytes are the first 128 bits of SHA-256 over the original size as eight little-endian bytes, filename including a terminating zero, and reconstructed file bytes. This detects accidental damage. It cannot authenticate a sender or keep the contents private.

Files are only offered for export after decoding, checksum and end-of-stream validation. The UI checks available space and requests confirmation before large expansions. As with any shared file, only open content from a trusted source.
