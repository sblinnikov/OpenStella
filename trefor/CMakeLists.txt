cmake_minimum_required(VERSION 3.10)

project(trefor C)

option(ENABLE_SANITIZERS "Enable AddressSanitizer and UndefinedBehaviorSanitizer" OFF)
option(ENABLE_VALGRIND "Run tests under Valgrind (mutually exclusive with ENABLE_SANITIZERS)" OFF)
option(BUILD_TREFOR_VARIANTS "Build trefor95 and treforifc variants" ON)

if(ENABLE_VALGRIND)
    if(ENABLE_SANITIZERS)
        set(ENABLE_SANITIZERS OFF CACHE BOOL
            "Enable AddressSanitizer and UndefinedBehaviorSanitizer" FORCE)
        message(STATUS
            "ENABLE_SANITIZERS is disabled because it is incompatible with ENABLE_VALGRIND")
    endif()

    find_program(VALGRIND_EXECUTABLE valgrind)
    if(NOT VALGRIND_EXECUTABLE)
        set(VALGRIND_EXECUTABLE
            "${CMAKE_CURRENT_SOURCE_DIR}/tests/tools/valgrind-mock")
        message(STATUS "Using valgrind-mock for infrastructure testing")
    endif()

    add_compile_options(-g -O0 -fno-omit-frame-pointer)
endif()

# The project predates C99.  Change this cache variable when the sources are
# ready for a newer language level.
set(TREFOR_C_STANDARD "gnu89" CACHE STRING "C language standard used by trefor")
add_compile_options(-std=${TREFOR_C_STANDARD})
add_definitions(-Dunix -DPOINTER)

if(ENABLE_SANITIZERS)
    if(CMAKE_C_COMPILER_ID MATCHES "GNU|Clang")
        add_compile_options(
            -g
            -O1
            -fno-omit-frame-pointer
            -fsanitize=address,undefined
            -Wall
            -Wextra
        )
        set(CMAKE_EXE_LINKER_FLAGS
            "${CMAKE_EXE_LINKER_FLAGS} -fsanitize=address,undefined")
    else()
        message(FATAL_ERROR
            "ENABLE_SANITIZERS requires a GCC or Clang C compiler")
    endif()
endif()

include_directories(
    "${CMAKE_CURRENT_SOURCE_DIR}"
    "${CMAKE_CURRENT_BINARY_DIR}"
)

set(GENERATED_HEADERS
    "${CMAKE_CURRENT_BINARY_DIR}/chargen.h"
    "${CMAKE_CURRENT_BINARY_DIR}/pass1dep.h"
    "${CMAKE_CURRENT_BINARY_DIR}/pass2dep.h"
    "${CMAKE_CURRENT_BINARY_DIR}/align.h"
)

add_executable(tun tun.c)
if(ENABLE_SANITIZERS)
    target_compile_options(tun PRIVATE -fno-sanitize-recover=undefined)
endif()

add_custom_command(
    OUTPUT ${GENERATED_HEADERS}
    COMMAND "${CMAKE_COMMAND}"
        "-DTUN_EXECUTABLE=$<TARGET_FILE:tun>"
        "-DTUN_WORKING_DIRECTORY=${CMAKE_CURRENT_BINARY_DIR}"
        -P "${CMAKE_CURRENT_SOURCE_DIR}/run_tun.cmake"
    DEPENDS tun trfgen.h trfcode.h
        "${CMAKE_CURRENT_SOURCE_DIR}/run_tun.cmake"
    WORKING_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}"
    COMMENT "Generating trefor configuration headers"
    VERBATIM
)

add_custom_target(conf DEPENDS ${GENERATED_HEADERS})
add_custom_target(configure_trefor DEPENDS conf)

add_executable(trf trfu.c)

add_library(pass1 OBJECT pass1.c)
add_library(pass2 OBJECT pass2.c)
add_library(dtcdia OBJECT dtcdia.c)
add_library(trefor_core OBJECT trefor.c)

foreach(tgt pass1 pass2 dtcdia trefor_core)
    add_dependencies(${tgt} conf)
endforeach()

add_executable(trefor
    $<TARGET_OBJECTS:trefor_core>
    $<TARGET_OBJECTS:pass1>
    $<TARGET_OBJECTS:pass2>
    $<TARGET_OBJECTS:dtcdia>
)

if(BUILD_TREFOR_VARIANTS)
 add_library(trefor95_core OBJECT trefor_95.c)
 add_library(pass2_95 OBJECT pass2_95.c)

 foreach(tgt trefor95_core pass2_95)
     add_dependencies(${tgt} conf)
 endforeach()

 add_executable(trefor95
     $<TARGET_OBJECTS:trefor95_core>
     $<TARGET_OBJECTS:pass1>
     $<TARGET_OBJECTS:pass2_95>
     $<TARGET_OBJECTS:dtcdia>
 )

 add_library(pass2ifc OBJECT pass2_95.c)
 add_dependencies(pass2ifc conf)
 target_compile_options(pass2ifc PRIVATE -include trfgenifc.h)

 add_executable(treforifc
     $<TARGET_OBJECTS:trefor95_core>
     $<TARGET_OBJECTS:pass1>
     $<TARGET_OBJECTS:pass2ifc>
     $<TARGET_OBJECTS:dtcdia>
 )

 add_custom_target(all95 DEPENDS trf trefor95)
 add_custom_target(allifc DEPENDS trf treforifc)
endif()

install(TARGETS trf trefor RUNTIME DESTINATION bin)
if(BUILD_TREFOR_VARIANTS)
 install(TARGETS trefor95 treforifc RUNTIME DESTINATION bin)
endif()

enable_testing()
find_package(Perl REQUIRED)

if(CMAKE_SYSTEM_NAME STREQUAL "Linux")
    set(TREFOR_ASAN_OPTIONS "detect_leaks=1:halt_on_error=0:print_stacktrace=1")
else()
    set(TREFOR_ASAN_OPTIONS "detect_leaks=0:halt_on_error=0:print_stacktrace=1")
endif()
set(TREFOR_TEST_ENVIRONMENT
    "ASAN_OPTIONS=${TREFOR_ASAN_OPTIONS}"
    "UBSAN_OPTIONS=print_stacktrace=1:halt_on_error=0"
)
if(ENABLE_VALGRIND)
    list(APPEND TREFOR_TEST_ENVIRONMENT
        "ENABLE_VALGRIND=ON"
        "TREFOR_VALGRIND_EXECUTABLE=${VALGRIND_EXECUTABLE}"
    )
endif()

file(GLOB TREFOR_CORPUS_FILES "${CMAKE_CURRENT_SOURCE_DIR}/tests/corpus/*.txt")
set(TREFOR_TEST_TARGETS trefor)
if(BUILD_TREFOR_VARIANTS)
    list(APPEND TREFOR_TEST_TARGETS trefor95 treforifc)
endif()

foreach(corpus_file IN LISTS TREFOR_CORPUS_FILES)
    get_filename_component(test_name "${corpus_file}" NAME_WE)
    file(GLOB corpus_include_files
        "${CMAKE_CURRENT_SOURCE_DIR}/tests/corpus/${test_name}_inc_*.inc"
    )
    foreach(test_target IN LISTS TREFOR_TEST_TARGETS)
        if(test_target STREQUAL "trefor")
            set(test_prefix "corpus")
        else()
            set(test_prefix "corpus_${test_target}")
        endif()
        set(test_work_dir
            "${CMAKE_CURRENT_BINARY_DIR}/corpus-tests/${test_target}/${test_name}")
        file(MAKE_DIRECTORY "${test_work_dir}")
        configure_file(
            "${corpus_file}"
            "${test_work_dir}/${test_name}.txt"
            COPYONLY
        )
        foreach(include_file IN LISTS corpus_include_files)
            get_filename_component(include_name "${include_file}" NAME)
            configure_file(
                "${include_file}"
                "${test_work_dir}/${include_name}"
                COPYONLY
            )
        endforeach()
        add_test(
            NAME "${test_prefix}_${test_name}"
            COMMAND "${CMAKE_COMMAND}"
                "-DTREFOR_EXECUTABLE=$<TARGET_FILE:${test_target}>"
                "-DINPUT_FILE=${test_name}.txt"
                "-DWORKING_DIRECTORY=${test_work_dir}"
                "-DENABLE_VALGRIND=${ENABLE_VALGRIND}"
                "-DVALGRIND_EXECUTABLE=${VALGRIND_EXECUTABLE}"
                -P "${CMAKE_CURRENT_SOURCE_DIR}/tests/run_corpus_case.cmake"
        )
        set_tests_properties("${test_prefix}_${test_name}" PROPERTIES
            WORKING_DIRECTORY "${test_work_dir}"
            TIMEOUT 30
            ENVIRONMENT "${TREFOR_TEST_ENVIRONMENT}"
        )
    endforeach()
endforeach()

foreach(test_target IN LISTS TREFOR_TEST_TARGETS)
    add_test(
        NAME "${test_target}_golden"
        COMMAND "${PERL_EXECUTABLE}"
            "${CMAKE_CURRENT_SOURCE_DIR}/tests/run_golden.t"
            "$<TARGET_FILE:${test_target}>"
            "${CMAKE_CURRENT_SOURCE_DIR}/tests/golden"
    )
    set_tests_properties("${test_target}_golden" PROPERTIES
        ENVIRONMENT "${TREFOR_TEST_ENVIRONMENT}"
    )
endforeach()
