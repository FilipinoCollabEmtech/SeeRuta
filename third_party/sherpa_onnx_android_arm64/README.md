# sherpa_onnx_android_arm64 (vendored, patched)

Copy of `sherpa_onnx_android_arm64` 2.0.2 from pub.dev (Apache-2.0, see
`LICENSE`), with two changes and one omission. Only the arm64-v8a libraries
are kept; the app ships arm64-v8a only (see the workflows).

## Why this exists

The app already runs PP-OCR through `flutter_onnxruntime`, whose
`libonnxruntime4j_jni.so` loads ONNX Runtime **at engine attach** — i.e. before
the first frame. The upstream sherpa package ships its own
`libonnxruntime.so` under the same file name, so both end up in the APK. They
are *not* interchangeable:

| library | needs from `libonnxruntime.so` |
| --- | --- |
| `flutter_onnxruntime`'s `libonnxruntime4j_jni.so` | `OrtGetApiBase@VERS_1.28.0`, `OrtSessionOptionsAppendExecutionProvider_CPU@VERS_1.28.0`, `..._Nnapi@VERS_1.28.0` |
| sherpa's `libsherpa-onnx-c-api.so` | `OrtGetApiBase@VERS_1.28.2` |

sherpa 2.0.2's `libonnxruntime.so` exports `VERS_1.28.2`; the ONNX Runtime AAR
that `flutter_onnxruntime` pulls from Maven (`onnxruntime-android:1.28.0`)
exports `VERS_1.28.0`. Whichever copy `packaging.jniLibs.pickFirsts` keeps,
the other plugin cannot load its symbols. When the Maven copy was replaced,
the OCR plugin's JNI failed during `onAttachedToEngine` and the app died before
showing its splash.

## What was changed

1. **No `libonnxruntime.so` is shipped here.** The app has exactly one ONNX
   Runtime, from `flutter_onnxruntime`'s Maven dependency.
2. `libsherpa-onnx-c-api.so` was patched so its one versioned reference
   resolves against that runtime: the single `VERS_1.28.2` string in
   `.dynstr` became `VERS_1.28.0` (same length; no offsets change), and the
   corresponding `vna_hash` in the `.gnu.version_r` section at offset
   `0x2470` was updated from `0x027bfe82` (`elf_hash("VERS_1.28.2")`) to
   `0x027bfe80` (`elf_hash("VERS_1.28.0")`). Without the hash patch, Android
   Bionic's dynamic linker rejects binding `OrtGetApiBase` and `dlopen` fails.
   The library still asks for the C API with `GetApi(26)`, and ONNX Runtime
   1.28.0 accepts versions 1–28, so the call succeeds.
3. `libsherpa-onnx-cxx-api.so` is unchanged. It only links against
   `libsherpa-onnx-c-api.so`; it has no direct ONNX Runtime symbol imports.

`libsherpa-onnx-c-api.so` is stripped upstream; nothing else in the file was
modified. To reproduce the patch:

```sh
python3 - <<'EOF'
p = "android/src/main/jniLibs/arm64-v8a/libsherpa-onnx-c-api.so"
data = bytearray(open(p, "rb").read())
assert data.count(b"VERS_1.28.2") == 1
data = data.replace(b"VERS_1.28.2", b"VERS_1.28.0")
old_hash = bytes.fromhex("82fe7b02") # elf_hash("VERS_1.28.2")
new_hash = bytes.fromhex("80fe7b02") # elf_hash("VERS_1.28.0")
assert data.count(old_hash) == 1
idx = data.find(old_hash)
assert idx == 0x2470
data[idx:idx+4] = new_hash
open(p, "wb").write(data)
EOF
```

## Keeping it working

If `sherpa_onnx` or `flutter_onnxruntime` is upgraded, re-check the two symbol
version strings with:

```sh
readelf -V libsherpa-onnx-c-api.so | grep -A3 "Version needs"
readelf -V libonnxruntime4j_jni.so | grep "VERS_"
```

Both should reference the same version, and the `libonnxruntime.so` that ends
up in the APK must export it (`readelf -V libonnxruntime.so`). The package is
selected through `dependency_overrides` in the app's `pubspec.yaml`.
