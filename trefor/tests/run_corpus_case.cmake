set(command)
if(ENABLE_VALGRIND)
    if(NOT VALGRIND_EXECUTABLE OR NOT EXISTS "${VALGRIND_EXECUTABLE}")
        message(FATAL_ERROR "Valgrind executable is unavailable: ${VALGRIND_EXECUTABLE}")
    endif()
    list(APPEND command
        "${VALGRIND_EXECUTABLE}"
        "--leak-check=full"
        "--show-leak-kinds=all"
        "--track-origins=yes"
        "--error-exitcode=1"
    )
endif()
list(APPEND command "${TREFOR_EXECUTABLE}" "${INPUT_FILE}" "." "0")

execute_process(
    COMMAND ${command}
    WORKING_DIRECTORY "${WORKING_DIRECTORY}"
    RESULT_VARIABLE result
    OUTPUT_VARIABLE stdout
    ERROR_VARIABLE stderr
)

set(output "${stdout}\n${stderr}")
if(ENABLE_VALGRIND AND
    (stderr MATCHES "ERROR SUMMARY: *[1-9][0-9]* errors?" OR
     stderr MATCHES "definitely lost: *[1-9][0-9,]* bytes?" OR
     stderr MATCHES "Invalid read|Invalid write|Conditional jump or move depends on uninitialised value"))
    message(FATAL_ERROR
        "Valgrind diagnostic while processing ${INPUT_FILE}:\n${output}")
endif()

if(output MATCHES
    "ERROR: AddressSanitizer|AddressSanitizer:DEADLYSIGNAL|LeakSanitizer: detected memory leaks|runtime error:|UndefinedBehaviorSanitizer")
    message(FATAL_ERROR
        "Sanitizer diagnostic while processing ${INPUT_FILE}:\n${output}")
endif()

if(ENABLE_VALGRIND AND result EQUAL 1)
    message(FATAL_ERROR
        "Valgrind reported errors while processing ${INPUT_FILE}:\n${output}")
endif()

if(NOT "${result}" MATCHES "^[0-9]+$")
    message(FATAL_ERROR
        "Preprocessor terminated abnormally while processing ${INPUT_FILE}: ${result}\n${output}")
endif()

if(result EQUAL 32 AND output MATCHES "Internal buffer is full")
    return()
endif()

if(NOT result EQUAL 0 AND NOT result EQUAL 4 AND NOT result EQUAL 8)
    message(FATAL_ERROR
        "Unexpected exit code ${result} while processing ${INPUT_FILE}:\n${output}")
endif()
