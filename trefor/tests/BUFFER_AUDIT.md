# Trefor fixed-buffer audit

Scope: C and header sources in this `trefor` directory. The first inventory and
reproduction results below record the initial pre-fix audit. The final status
section records the subsequent bounds fixes and verification.

| Source | Buffer or limit | Capacity | Boundary review |
|---|---|---:|---|
| `pass1.c:37-48, 505-515` | `Card` (`LC=256`) | 513 bytes | `fgets` bounds a card read, but the header-padding `memset` uses `LC-lcard-1`; for `lcard >= LC`, the negative length converts to a large `size_t`. No `lcard < LC` guard protects it. |
| `pass1.c:54, 1198-1216, 1224-1235` | `FileName` (`LC`) | 256 bytes | Include-name characters and the terminator/extension use an incremented, one-based index without a length guard. Long include names can write past the array. |
| `pass1.c:77-79, 1138-1152, 1257`; `tree.h:87-118`; `trfgen.h:5-13` | `Tnode`, `Opcon`, `Plind` node tables (`NODEMAX`) | 2,048 entries | New-node writes and the subsequent `Plind[Lnodes]` write are not protected by a capacity check. The latter is out of bounds at `Lnodes == NODEMAX`. |
| `pass1.c:77-79, 1138-1152, 1257`; `tree.h:87-118`; `trfgen.h:5-13` | `Lind` global local-index storage (`LINDMAX`) | 8,192 entries | Initial finding: cursor writes lacked an upper-bound check. The final fix checks `Clind` and each local index before writing. |
| `pass1.c:154-156, 664-680, 1257` | `Cind`, `Root` (`LC`) | 256 entries each | Initial finding: cursors could reach index 256. The final fix rejects the next increment before the write; maximum index is 255. |
| `pass1.c:353-372, 189-223`; `trfgen.h:21-25`; `tun.c:81-82, 247-274` | Profile synonym tables `Pslsl`, `Order`, `Tslsl` (`SWMAX`) | 65, 64, 1,024 entries | Initial finding: no count cap. The final fix validates count and byte capacity; 27 added synonyms pass and the 28th is rejected. |
| `pass1.c:58, 793-801, 1247-1249`; `trfgen.h:32-33` | Include-level stacks `Oldlis`, `Oldlst` (`MAXLEVEL`) | 5 entries each | The `Incl00 < MAXLEVEL` guard permits a push from level 4, then increments to index 5 before writing. Valid array indices are 0–4. |
| `pass1.c:83-86, 594-598, 619-665, 745-772, 775-780, 1001-1054`; `tree.h:95-107`; `trfgen.h:11-13, 17, 43-45` | Alias, case, procedure and call tables (`NDEFMAX`, `LDEFMAX`, `NCASEMAX`, `PROCMAX`, `CALLMAX`) | 2,048 aliases; 30,000 definition bytes; 200 cases; 32 procedures; 256 calls | Counters such as `Ndef`, `Calias`, `Jcase`, `Nproc`, and `Ncall` are incremented and then used as indices without checks. One-based `Palias[Ndef+1]` can exceed its table; the other stacks can exceed their declared capacities. |
| `pass2.c:271-275, 377-380, 439-441, 489-491`; `pass2_95.c:272-276, 378-381, 440-442, 491-493`; `trfgen.h:27` | `Alias`, `Lindt`, `VARLV` (`LC`) | 256 entries each | `Alias` and `Lindt` writes are bounded to valid one-based indexes; `VARLV` remains a separate unchecked limit outside the final six findings. |
| `pass2.c:251-255, 664-671, 713-717`; `pass2_95.c:252-256, 665-672, 714-718`; `trfgen.h:15` | `VARDO` (`NDOMAX`) | 64 entries | The DO-variable cursor starts at 1 and advances for each alphanumeric character without checking the array capacity. |
| `pass2.c:250-289, 365-403, 513-516, 643-647, 658-672, 773-786, 899`; corresponding sites in `pass2_95.c`; `trfgen.h:15-19, 37, 39, 43` | Node/alias/state/loop/procedure stacks (`STNODE`, `STALS`, `NSTATEMAX`, `NDOMAX`, `PROCMAX`) | 500, 200, 256, 64, 32 entries | Pushes increment cursors and immediately index arrays without capacity checks. Several stacks are one-based; case/select processing may advance `Ssptr` by `2*Nc`. |
| `trfu.c:91-99, 359-375` | `Letters[].Rule` (`RULE_LEN`) | 32 bytes | Initial finding: a 32-character rule put its terminator out of bounds. The final fix permits at most 31 characters. |
| `trfu.c:74, 97-98, 435-444, 713-724` | `Actions[].command`, `Letters[].Contents` | 128 bytes each | Initial finding: config/CLI strings were unchecked. The final fix validates each source length before copying or concatenating. |
| `trefor.c:235-258, 317-348`; corresponding code in `trefor_95.c` | `path`, `Temp`, `fname` | 200, 256, 256 bytes | Initial finding: path joins and output-path composition were unchecked, and an empty output directory underflowed. The final fix validates each composed length and rejects the empty argument. |
| `trefor.c:53-59, 364-380`; `tree.h:87-107`; `trfgen.h:5-13` | Heap-backed `text`, `Lind`, `Atext` partitions | Macro-derived | Allocation failure is checked; the partitions use matching sizes. `CheckText` rejects `ltext >= NTEXTMAX`, and normal text append macros check the updated position. No independent allocation-size flaw was identified in those paths. |
| `pass2.c:266, 976-979, 1003-1004, 1042-1043`; corresponding code in `pass2_95.c`; `trfgen.h:27-29` | `Outcard` and output column limit (`LCOUT`) | `LC+2` bytes; 72 columns (192/132 in alternate variants) | Writer flushes at `LCOUT`; reviewed copy ranges fit the configured buffer under current transitions. Retain boundary tests if writer-state logic or `LCOUT` changes. |
| `dtcdia.c:11-54`; `tun.c:104-105, 139-159, 202-225, 247-274, 500-537` | Diagnostic and generator lookup/alignment arrays | Fixed arrays | Current diagnostic callers reserve the final NUL byte; tuning byte tables and alignment writes fit their declared extents. No input-driven boundary issue was identified in these sites. |

## Historical input-driven reproductions (before fixes)

`tests/generate_corpus.py` generates the boundary families below. The full
generated corpus is registered by the existing `tests/corpus/*.txt` CMake
glob; matching `.inc` files are copied beside their test input and every
corpus test has a 30-second CTest timeout. Large inputs are generated rather
than stored as multi-megabyte files. The observations in this table describe
the initial sanitizer run, not the current fixed build.

| Corpus files | Intended limit | Observed result |
|---|---|---|
| `21_card_header_{255,256,257,511}` | `Card` padding near `LC=256` | 255 is sanitizer-clean; 256 and above produce `negative-size-param` at `pass1.c:513`. |
| `22_local_index_{255,256,257}` | Long index/header text | Each hits the earlier `Card` padding failure at `pass1.c:513`; these do not isolate `Cind`/`Root`. |
| `23_include_name_{254,255,256}` | `FileName[LC]` and extension writes | All three trigger ASan; 255/256 also trigger UBSan at `pass1.c:1226`/`1213`. The 254 case also exposes an out-of-bounds read through `fopenUsingPath`. |
| `24_alias_name_{254,255,256}` | Pass-two `Alias[LC]` | 254/255 are sanitizer-clean; 256 triggers ASan/UBSan at `pass2.c:440`. |
| `25_alias_count_{2046,2047,2048}` | Alias count table (`NDEFMAX`) | 2046/2047 are sanitizer-clean; 2048 triggers heap-buffer-overflow at `pass1.c:580`. |
| `26_definition_text_{29999,30000,30001}` | Definition text pool (`LDEFMAX`) | No sanitizer finding at these sizes; the current templates did not demonstrate crossing the effective pool boundary. |
| `27_include_depth_{4,5,6}` plus `.inc` chain | Include stack (`MAXLEVEL=5`) | Depth 4 is sanitizer-clean; depth 5/6 trigger out-of-bounds access at `pass1.c:1248`. |
| `28_node_count_{2046,2047,2048}` | Node table (`NODEMAX=2048`) | 2046 is sanitizer-clean; 2047/2048 trigger at `pass1.c:1141` (index 2048). |
| `29_local_index_pool_{1638,1639,1640}` | Aggregate local-index storage (`LINDMAX`) | No sanitizer finding at these sizes; this input shape did not demonstrate crossing the effective limit. |
| `30_do_variable_{63,64,65}` | `VARDO[NDOMAX=64]` | 63 is sanitizer-clean; 64/65 trigger at `pass2.c:666`. |
| `31_do_depth_{63,64,65}` | DO stack (`NDOMAX=64`) | All three trigger at `pass2.c:671` (index 64). |
| `32_if_depth_{255,256,257}` | State stack (`NSTATEMAX=256`) | All three trigger at `pass2.c:643` (index 256). |
| `33_case_depth_{199,200,201}` | Case stack / pass-two state stack | Depth 199 triggers at `pass2.c:774`; 200/201 trigger at `pass1.c:745`. |
| `34_alias_depth_{199,200,201}` | Pass-two alias stack (`STALS=200`) | 199/200 are sanitizer-clean; 201 triggers at `pass2.c:514`. |
| `36_main_text_{2399999,2400000,2400001}` | Main text capacity (`NTEXTMAX`) | All report `Internal buffer is full` and exit 32 without sanitizer findings; the test runner accepts this specific checked limit error. |
| `37_procedure_count_{31,32,33}` | Procedure table (`PROCMAX=32`) | 31 is sanitizer-clean; 32/33 trigger at `pass1.c:641`. |
| `38_call_count_{254,255,256}` | Call table (`CALLMAX=256`) | 254/255 are sanitizer-clean; 256 triggers heap-buffer-overflow at `pass1.c:1054`. |

`Cind`/`Root` with a single component longer than 255 characters cannot be
isolated via an ordinary input line: the earlier `Card` padding fault occurs
first. `LDEFMAX` and `LINDMAX` cases remain useful boundary probes, but their
current templates did not reproduce an overflow and should not be described as
confirmed findings.

Some audited inputs are not directly expressible as a `.trf` corpus case:
`trfu` consumes configuration/command-line data, while `tun` loads the profile
synonym table. Their risks are retained in this inventory and should be tested
with dedicated executable-level fixtures if those utilities are included in a
later sanitizer test harness.

## Initial sanitizer results (before fixes)

Command:

```sh
cmake -S . -B build-asan -DENABLE_SANITIZERS=ON \
  -DCMAKE_BUILD_TYPE=RelWithDebInfo
cmake --build build-asan --parallel
ctest --test-dir build-asan --output-on-failure
```

Initial run: **72 corpus cases plus `trefor_golden` (73 CTest tests)**. The
golden suite and 42 CTest cases passed; **30 corpus cases failed because ASan
and/or UBSan reported the expected bugs**. These failing tests are intentional
regressions retained for source fixes. On this Darwin build LeakSanitizer was
disabled because the platform ASan runtime does not support `detect_leaks=1`.

The following are the complete application stack frames from the first
sanitizer trace for each distinct reproduced path. CTest output also contains
ASan memory-region/shadow-byte details. Addresses and runtime frames are
process-specific; source frames are stable.

### Reproduced traces

**Long card / long local-index headers** — `21_card_header_256`,
`21_card_header_257`, `21_card_header_511`, and `22_local_index_255/256/257`.
ASan reports `negative-size-param` from a negative `memset` length; the local
index cases reach the same earlier fault.

```text
#0 __asan_memset
#1 pass1 pass1.c:513
#2 main trefor.c:412
#3 start
SUMMARY: AddressSanitizer: negative-size-param pass1.c:513 in pass1
```

**Include name length 254** — `23_include_name_254`. The extension copy writes
past `FileName`; a subsequent attempted open also reads beyond that global.

```text
#0 __asan_memcpy
#1 pass1 pass1.c:1235
#2 main trefor.c:412
#3 start
SUMMARY: AddressSanitizer: global-buffer-overflow pass1.c:1235 in pass1
```

```text
#0 fopen
#1 fopenUsingPath trefor.c:152
#2 pass1 pass1.c:1242
#3 main trefor.c:412
#4 start
SUMMARY: AddressSanitizer: global-buffer-overflow trefor.c:152 in fopenUsingPath
```

**Include name length 255** — `23_include_name_255`. UBSan reports index 256
at `pass1.c:1226`; ASan confirms the write:

```text
#0 pass1 pass1.c:1226
#1 main trefor.c:412
#2 start
SUMMARY: AddressSanitizer: global-buffer-overflow pass1.c:1226 in pass1
```

**Include name length 256** — `23_include_name_256`. UBSan and ASan report
index 256 at `pass1.c:1213`:

```text
#0 pass1 pass1.c:1213
#1 main trefor.c:412
#2 start
SUMMARY: AddressSanitizer: global-buffer-overflow pass1.c:1213 in pass1
```

**Alias name length 256** — `24_alias_name_256`; UBSan and ASan identify
`Alias[256]`:

```text
#0 pass2 pass2.c:440
#1 main trefor.c:416
#2 start
SUMMARY: AddressSanitizer: global-buffer-overflow pass2.c:440 in pass2
```

**Alias count 2048** — `25_alias_count_2048`; heap write past the allocation:

```text
#0 pass1 pass1.c:580
#1 main trefor.c:412
#2 start
allocated by:
#0 malloc
#1 main trefor.c:368
SUMMARY: AddressSanitizer: heap-buffer-overflow pass1.c:580 in pass1
```

**Include depth 5/6** — `27_include_depth_5/6`; UBSan reports index 5 and ASan
confirms the `Oldlis` write:

```text
#0 pass1 pass1.c:1248
#1 main trefor.c:412
#2 start
SUMMARY: AddressSanitizer: global-buffer-overflow pass1.c:1248 in pass1
```

**Node count 2047/2048** — `28_node_count_2047/2048`; UBSan reports index
2048 and ASan confirms the `Tnode` write:

```text
#0 pass1 pass1.c:1141
#1 main trefor.c:412
#2 start
SUMMARY: AddressSanitizer: global-buffer-overflow pass1.c:1141 in pass1
```

**DO variable length 64/65** — `30_do_variable_64/65`; UBSan reports index 64:

```text
#0 pass2 pass2.c:666
#1 main trefor.c:416
#2 start
SUMMARY: AddressSanitizer: global-buffer-overflow pass2.c:666 in pass2
```

**DO nesting 63/64/65** — `31_do_depth_63/64/65`; UBSan reports index 64:

```text
#0 pass2 pass2.c:671
#1 main trefor.c:416
#2 start
SUMMARY: AddressSanitizer: global-buffer-overflow pass2.c:671 in pass2
```

**IF nesting 255/256/257** — `32_if_depth_255/256/257`; UBSan reports index
256:

```text
#0 pass2 pass2.c:643
#1 main trefor.c:416
#2 start
SUMMARY: AddressSanitizer: global-buffer-overflow pass2.c:643 in pass2
```

**Case nesting 199** — `33_case_depth_199`; the pass-two state index exceeds
the 256-element stack:

```text
#0 pass2 pass2.c:774
#1 main trefor.c:416
#2 start
SUMMARY: AddressSanitizer: global-buffer-overflow pass2.c:774 in pass2
```

**Case nesting 200/201** — `33_case_depth_200/201`; UBSan reports index 200:

```text
#0 pass1 pass1.c:745
#1 main trefor.c:412
#2 start
SUMMARY: AddressSanitizer: global-buffer-overflow pass1.c:745 in pass1
```

**Alias expansion depth 201** — `34_alias_depth_201`; UBSan reports index 200:

```text
#0 pass2 pass2.c:514
#1 main trefor.c:416
#2 start
SUMMARY: AddressSanitizer: global-buffer-overflow pass2.c:514 in pass2
```

**Procedure count 32/33** — `37_procedure_count_32/33`; UBSan reports index 32:

```text
#0 pass1 pass1.c:641
#1 main trefor.c:412
#2 start
SUMMARY: AddressSanitizer: global-buffer-overflow pass1.c:641 in pass1
```

**Call count 256** — `38_call_count_256`; heap write past the call allocation:

```text
#0 pass1 pass1.c:1054
#1 main trefor.c:412
#2 start
allocated by:
#0 malloc
#1 main trefor.c:367
SUMMARY: AddressSanitizer: heap-buffer-overflow pass1.c:1054 in pass1
```

Some audited inputs are not directly expressible as a `.trf` corpus case:
`trfu` consumes configuration/command-line data, while `tun` loads the profile
synonym table. They were checked with temporary executable-level fixtures.

## Final verification

- Regular CTest: **73/73**; ASan/UBSan CTest: **73/73**.
- Golden regression runner: **60/60**.
- `corpus_22_local_index_256` and `_257`: pass with no sanitizer diagnostics.
- Temporary boundary checks: profile synonyms 27 accepted/28 rejected;
  empty and oversized output directories rejected; oversized composed paths,
  include search paths, rules, configuration commands, filenames, and
  compiler-option strings handled without sanitizer findings.
- OpenStella scan: **42/42** files checked; **0** sanitizer findings,
  crashes, or timeouts. Of these, 24 exited successfully and 18 had ordinary
  nonzero processing results.

LeakSanitizer is disabled on this Darwin/AppleClang runtime; ASan and UBSan
were enabled.
