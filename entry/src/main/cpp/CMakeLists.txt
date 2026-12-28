cmake_minimum_required(VERSION 3.16)
project(concord)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# libconcord.so is produced by scripts/build-concord-ohos.sh into
# entry/libs/arm64-v8a/. The app must also compile without it (stub mode).
set(CONCORD_LIB "${CMAKE_CURRENT_SOURCE_DIR}/../../libs/${OHOS_ARCH}/libconcord.so")
message(STATUS "FlClash bridge: OHOS_ARCH=${OHOS_ARCH} CONCORD_LIB=${CONCORD_LIB}")

add_library(concordbridge SHARED napi_init.cpp)

if(EXISTS "${CONCORD_LIB}")
  message(STATUS "FlClash bridge: linking real Concord core")
  target_compile_definitions(concordbridge PRIVATE FLCLASH_HAVE_CONCORD=1)
  add_library(concord_core SHARED IMPORTED)
  set_target_properties(concord_core PROPERTIES IMPORTED_LOCATION "${CONCORD_LIB}")
  target_link_libraries(concordbridge PUBLIC concord_core)
  # Package the exact core we linked next to the bridge in the HAP.
  add_custom_command(TARGET concordbridge POST_BUILD
    COMMAND ${CMAKE_COMMAND} -E copy_if_different "${CONCORD_LIB}" "$<TARGET_FILE_DIR:concordbridge>/libconcord.so"
    COMMENT "Packaging libconcord.so next to libconcord bridge")
else()
  message(STATUS "FlClash bridge: libconcord.so absent -> stub build (run scripts/build-concord-ohos.sh)")
endif()

target_link_libraries(concordbridge PUBLIC libace_napi.z.so libhilog_ndk.z.so)
