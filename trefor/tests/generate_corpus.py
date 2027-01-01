#!/usr/bin/env python3
"""Generate the Trefor sanitizer corpus from documented language examples."""

from pathlib import Path


CORPUS = Path(__file__).parent / "corpus"


def write(name: str, content: str | bytes) -> None:
    path = CORPUS / name
    if isinstance(content, str):
        path.write_bytes(content.encode("ascii"))
    else:
        path.write_bytes(content)


def base_name(index: int, width: int, alphabet: str) -> str:
    value = index
    digits = []
    for _ in range(width):
        digits.append(alphabet[value % len(alphabet)])
        value //= len(alphabet)
    return "".join(reversed(digits))


def write_buffer_boundary_cases() -> None:
    for length in (255, 256, 257, 511):
        header = "%_A:" + "X" * (length - len("%_A:"))
        write(
            f"21_card_header_{length}.txt",
            "PROGRAM HEADER;\n<*A: request *>;\nEND;\n"
            + header
            + "\n",
        )

    for length in (255, 256, 257):
        index = "A" * length
        write(
            f"22_local_index_{length}.txt",
            "PROGRAM LOCALINDEX;\n"
            f"<*{index}: request *>;\n"
            "END;\n"
            f"%{index}:\nX=1;\n",
        )

    for length in (254, 255, 256):
        name = "i" * length
        write(
            f"23_include_name_{length}.txt",
            f"PROGRAM INCLUDENAME;\n_Include {name};\nEND;\n",
        )

    for length in (254, 255, 256):
        name = "A" * length
        write(
            f"24_alias_name_{length}.txt",
            "_Define\n"
            f"@{name} 1\n"
            ";\nPROGRAM ALIASNAME;\n"
            f"X=@{name};\nEND;\n",
        )

    for count in (2046, 2047, 2048):
        definitions = [
            f"@A{index:04d} {index % 10}" for index in range(count)
        ]
        write(
            f"25_alias_count_{count}.txt",
            "_Define\n"
            + "\n".join(definitions)
            + "\n;\nPROGRAM ALIASCOUNT;\nX=@A0000;\nEND;\n",
        )

    for value_chars in (29999, 30000, 30001):
        count = 128
        base, remainder = divmod(value_chars, count)
        definitions = []
        for index in range(count):
            length = base + (1 if index < remainder else 0)
            definitions.append(f"@D{index:03d} " + "X" * length)
        write(
            f"26_definition_text_{value_chars}.txt",
            "_Define\n"
            + "\n".join(definitions)
            + "\n;\nPROGRAM DEFTEXT;\nEND;\n",
        )

    for size in (2_399_999, 2_400_000, 2_400_001):
        prefix = b"_Fortran\nPROGRAM TEXTLIMIT;\n"
        suffix = b"END;\n"
        payload_size = size - len(prefix) - len(suffix)
        repeat_count, remainder = divmod(payload_size, len(b"X=1;\n"))
        content = prefix + b"X=1;\n" * repeat_count + b" " * remainder + suffix
        assert len(content) == size
        write(f"36_main_text_{size}.txt", content)

    for depth in (4, 5, 6):
        stem = f"27_include_depth_{depth}"
        write(
            f"{stem}.txt",
            f"PROGRAM INCLUDEDEPTH;\n_Include {stem}_inc_1;\nEND;\n",
        )
        for level in range(1, depth + 1):
            contents = (
                f"_Include {stem}_inc_{level + 1};\n"
                if level < depth
                else "X=1;\n"
            )
            write(f"{stem}_inc_{level}.inc", contents)

    alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
    for count in (2046, 2047, 2048):
        names = [base_name(index, 3, alphabet) for index in range(count)]
        requests = [f"<*{name}: node *>;\n" for name in names]
        definitions = [f"%{name}:\nX=1;\n" for name in names]
        write(
            f"28_node_count_{count}.txt",
            "PROGRAM NODECOUNT;\n"
            + "".join(requests)
            + "END;\n"
            + "".join(definitions),
        )

    for count in (1638, 1639, 1640):
        names = [base_name(index, 5, alphabet) for index in range(count)]
        requests = [f"<*{name}: node *>;\n" for name in names]
        definitions = [f"%{name}:\nX=1;\n" for name in names]
        write(
            f"29_local_index_pool_{count}.txt",
            "PROGRAM INDEXPOOL;\n"
            + "".join(requests)
            + "END;\n"
            + "".join(definitions),
        )

    for length in (63, 64, 65):
        variable = "I" * length
        write(
            f"30_do_variable_{length}.txt",
            "PROGRAM DOVARIABLE;\n"
            f"_Do {variable}=1,2;\nX=1;\n_Od;\nEND;\n",
        )

    for depth in (63, 64, 65):
        write(
            f"31_do_depth_{depth}.txt",
            "PROGRAM DODEPTH;\n"
            + "_Do I=1,2;\n" * depth
            + "X=1;\n"
            + "_Od;\n" * depth
            + "END;\n",
        )

    for depth in (255, 256, 257):
        write(
            f"32_if_depth_{depth}.txt",
            "PROGRAM IFDEPTH;\n"
            + "_If A.GT.B _Then\n" * depth
            + "X=1;\n"
            + "_Fi;\n" * depth
            + "END;\n",
        )

    for depth in (199, 200, 201):
        nested_cases = ["PROGRAM CASEDEPTH;\n"]
        nested_cases.extend("_Case K _Of\n_1\n" for _ in range(depth))
        nested_cases.append("X=1;\n")
        nested_cases.extend("_2 X=2;\n_Esac;\n" for _ in range(depth))
        nested_cases.append("END;\n")
        write(f"33_case_depth_{depth}.txt", "".join(nested_cases))

    for depth in (199, 200, 201):
        definitions = []
        for index in range(depth):
            name = f"A{index:03d}"
            value = f"@A{index + 1:03d}" if index + 1 < depth else "1"
            definitions.append(f"@{name} {value}")
        write(
            f"34_alias_depth_{depth}.txt",
            "_Define\n"
            + "\n".join(definitions)
            + "\n;\nPROGRAM ALIASDEPTH;\nX=@A000;\nEND;\n",
        )

    for count in (31, 32, 33):
        procedures = [
            f"_Proc @P{index:02d};\n_Return;\n" for index in range(count)
        ]
        calls = [f"_Call @P{index:02d};\n" for index in range(count)]
        write(
            f"37_procedure_count_{count}.txt",
            "".join(procedures)
            + "PROGRAM PROCCOUNT;\n"
            + "".join(calls)
            + "END;\n",
        )

    for count in (254, 255, 256):
        calls = ["_Call @P;\n" for _ in range(count)]
        write(
            f"38_call_count_{count}.txt",
            "_Proc @P;\n_Return;\n"
            "PROGRAM CALLCOUNT;\n"
            + "".join(calls)
            + "END;\n",
        )


def main() -> None:
    CORPUS.mkdir(parents=True, exist_ok=True)

    write("01_empty.txt", b"")
    write("02_whitespace_only.txt", "   \n\t\t\n       \t \n\n\t\n")
    write("03_minimal_valid.txt", "PROGRAM MINIMAL\nEND\n")
    write(
        "04_basic_directives.txt",
        """_Fortran
_Define
@ONE 1
@TWO 2
;
_Deflist @A,@B,@C;
_Label @DONE;
PROGRAM BASIC;
%_Body:
I=@ONE+@TWO;
_Trace 'WRITE(6,*)'
_Outcom This is an output comment
END
""",
    )
    write(
        "05_all_keywords.txt",
        """_Fortran
-- Reserved format names: _Trefor _Fortran _REXX _Pascal _C
_Define
@VALUE 1
;
_Deflist @A,@B,@C;
_Label @L1,@L2;
_Offprint
_Onprint
_Trace 'WRITE(6,*)'
PROGRAM KEYWORDS;
%_Main:
_If A .GT. 0 _Then
  _While I .LT. N _Do
    _Do 10 J=1,N
      A=A+@VALUE;
    _Od;
  _Od;
_Else
  _Repeat
    I=I+1;
  _Until I .GE. N;
_Fi;
_Case A;
_Select A;
_Of 1:
  A=A+1;
_Other:
  A=A-1;
_Esac;
_Proc @WORK;
  _Return;
_Call @WORK;
_Leave;
_Iterate;
_Include missing;
_IncludeN missing;
END
""",
    )

    nested = []
    for level in range(20):
        nested.append(f"_While I .LT. {level + 1} _Do\n")
    nested.append("I=I+1;\n")
    nested.extend(" _Od;\n" for _ in range(20))
    write("06_deep_nesting.txt", "_Fortran\nPROGRAM NESTED;\n" + "".join(nested) + "END\n")

    write("07_long_single_line.txt", "X" * (64 * 1024 - 1))
    write("08_many_short_lines.txt", "X=1;\n" * 50_001)

    identifiers = [f"@{'A' * size}" for size in (64, 256, 1024)]
    definitions = "\n".join(f"{name} 1" for name in identifiers)
    usage = "\n".join(f"X={name};" for name in identifiers)
    write(
        "09_long_identifiers.txt",
        f"_Fortran\n_Define\n{definitions}\n;\nPROGRAM LONGNAMES;\n%_Body:\n{usage}\nEND\n",
    )

    aliases = [f"@M{i:04d} X{i:04d}" for i in range(1200)]
    uses = [f"Y={name.split()[0]};" for name in aliases]
    write(
        "10_many_symbols.txt",
        "_Fortran\n_Define\n"
        + "\n".join(aliases)
        + "\n;\nPROGRAM SYMBOLS;\n%_Body:\n"
        + "\n".join(uses)
        + "\nEND\n",
    )

    write(
        "11_comments_and_strings.txt",
        """-- comment at the beginning
PROGRAM COMMENTS;
X=1; -- comment after code
/* multi-line comment
   -- comment nested in a block comment
   /* nested comment */
*/
S='single quote: ''';
T="double quote with ' apostrophe";
/* intentionally unclosed trailing comment
""",
    )
    write(
        "12_boundary_numbers.txt",
        """_Fortran
PROGRAM NUMBERS;
A=0;
B=-1;
C=32767;
D=32768;
E=65535;
F=2147483647;
G=999999999999;
END
""",
    )
    write(
        "13_unclosed_blocks.txt",
        """_Fortran
PROGRAM UNCLOSED;
_If A .GT. 0 _Then
  _While I .LT. N _Do
    X=(A+B;
/* open comment
_Define
@UNFINISHED 'unterminated sequence
""",
    )
    write(
        "14_invalid_syntax.txt",
        """_Fortran
PROGRAM INVALID;
_Define ();
_Deflist ;
_UnknownKeyword A B;
_If _Then _Fi;
_Include ;
END
""",
    )
    write(
        "15_recursive_or_self_ref.txt",
        """_Fortran
PROGRAM RECURSIVE;
_Proc @SELF;
  _If N .GT. 0 _Then
    N=N-1;
    _Call @SELF;
  _Fi;
  _Return;
_Call @SELF;
END
""",
    )
    write(
        "16_special_and_non_ascii.txt",
        b"_Fortran\r\nPROGRAM SPECIAL;\r\n"
        b"-- control bytes: \t\v\f and high bytes: \x80\xff\r\n"
        b"X='non-ascii: \xc3\xa9';\r\nEND\r\n",
    )
    write("17_null_bytes.txt", b"_Fortran\nPROGRAM NUL;\nX=1;\x00Y=2;\n_Def\x00ine @A 1;\nEND\n")
    write("18_no_trailing_newline.txt", b"_Fortran\nPROGRAM NO_NEWLINE;\nX=1;\nEND")
    write(
        "19_mixed_line_endings.txt",
        b"_Fortran\r\nPROGRAM MIXED;\nX=1;\rY=2;\r\nEND\n",
    )

    stress = [
        "_Fortran\n",
        "_Define\n@ONE 1\n@TWO 2\n;\n",
        "PROGRAM STRESS;\n",
        "%_Body:\n",
        "_While I .LT. 20 _Do\n" * 16,
        "I=I+@ONE+@TWO;\n",
        "_Od;\n" * 16,
        "LONG=" + "X" * (64 * 1024) + ";\n",
        "VALUE=123456789;\n" * 190_000,
        "END\n",
    ]
    write("20_large_stress.txt", "".join(stress))
    write_buffer_boundary_cases()

    print(f"Generated {len(list(CORPUS.glob('*.txt')))} corpus files in {CORPUS}")


if __name__ == "__main__":
    main()
