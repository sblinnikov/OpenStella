# Trefor language coverage

The test inputs in `golden/` follow the documented language and examples in
[`../trefor.html`](../trefor.html). `test_trefor_lang` runs each input through
the built `trefor` executable and compares the Fortran output to its checked-in
golden file.

| Documented element | Golden test |
|---|---|
| Default `_Trefor` mode, semicolon-delimited statements, generated `_Do` label | `trefor_default_operators` |
| `_Fortran` section and pass-through text | `fortran_passthrough` |
| Switching `_REXX`, `_Pascal`, `_C`, `_Trefor`, `_Fortran` input sections; C `--` decrement token | `language_modes` |
| Case-insensitive reserved words and ignored digits in a reserved word | `reserved_word_forms` |
| Root and nested child nodes, short/long indices, `.` global-index separator, child requests/text | `tree_nodes_short_long` |
| Design request with local index and specification; multiline, `--`, and line comments | `node_request_comments` |
| `_Do`/`_Od`, nested loops, and square-bracket loop body | `do_and_bracket` |
| `_While`/`_Do`/`_Od` | `while_loop` |
| `_Repeat`/`_Until` | `repeat_until` |
| `_If`/`_Then`/`_Else`/`_Fi` | `if_then_else` |
| `_Case`/`_Of` numbered alternatives/`_Esac` | `case_of` |
| `_Select` numbered predicates and bodies/`_End` | `select_end` |
| `_Leave` and `_Iterate`, targeting a loop and `All` nested loops | `leave_iterate` |
| `_Define`, alias expansion, quoted definitions, and alias composition | `define_aliases` |
| `_Deflist` declaration syntax and `_Label` generated labels | `deflist_and_labels` |
| `_Trace`, `_Outcom`, `_Offprint`, `_Onprint` | `trace_print_outcom` |
| `_Proc`, `_Call`, `_Return` | `procedures` |
| `_Include` and `_IncludeN` with `.inc` files | `include_modes` |
| `^`, `&`, `!` logical operators and `[Op.sequence]` before an expression | `logic_in_design_request` |
| Design requests used as `_While` condition and loop-body substitutions | `condition_design_request` |

The documented reserved-word list does not define `_Undef`; no undefinition
directive is claimed or tested. `_Include` and `_IncludeN` are exercised
together; recursive includes and malformed syntax are covered separately by
the sanitizer corpus rather than by golden-output tests.

The documented `_Deflist` output names (`z00001`, etc.) are not asserted: the
current C preprocessor emits truncated names when those aliases are expanded.
Likewise, relation symbols such as `>` and `==` are documented as equivalents
of `.GT.` and `.EQ.`, but the current C version preserves them literally in
the tested output; the golden fixtures use the canonical Fortran forms instead.
These observed implementation/documentation differences are intentionally not
stored as expected output.

Golden outputs are generated with the current `trefor` binary and reviewed
against the corresponding examples/rules in the language documentation. The
fixtures intentionally assert the tool's documented generated labels and
Fortran-section marker, not incidental listing-file output.
