# Builds paper_io_host.exe, the helper program that talks to the scanner
# drivers, and puts it into the application that uses this plugin.
#
# The plugin has no native code of its own: the Dart side starts the program
# and talks to it through its input and output (docs/architecture.md).

# The Flutter tooling requires that developers have a version of Visual Studio
# installed that includes CMake 3.14 or later. Do not raise this version.
cmake_minimum_required(VERSION 3.14)
project(paper_io LANGUAGES NONE)

find_program(PAPER_IO_DOTNET dotnet)
if(NOT PAPER_IO_DOTNET)
  message(FATAL_ERROR
    "paper_io: the .NET SDK is needed to build paper_io_host.exe, but the "
    "dotnet command was not found. Get the SDK from "
    "https://dotnet.microsoft.com/download")
endif()

# The application reaches this folder through a link in its build folder.
# REALPATH names the folder that the sources are really in.
get_filename_component(HOST_PROJECT_DIR
  "${CMAKE_CURRENT_SOURCE_DIR}/../host/src/PaperIo.Host" REALPATH)
set(HOST_BUILD_DIR "${CMAKE_CURRENT_BINARY_DIR}/host")
set(HOST_PUBLISH_DIR "${HOST_BUILD_DIR}/publish")
set(HOST_STAMP "${HOST_BUILD_DIR}/published.stamp")

# The program is built again when a file of its project changes. The folders
# bin and obj there are left by a build made in that folder; they are not
# sources.
file(GLOB_RECURSE HOST_SOURCES CONFIGURE_DEPENDS "${HOST_PROJECT_DIR}/*")
list(FILTER HOST_SOURCES EXCLUDE REGEX "/(bin|obj)/")

# Removing a file changes no timestamp, so the list of the files is an input
# as well. It is written again only when it changes.
set(HOST_SOURCE_LIST "${HOST_BUILD_DIR}/sources.txt")
string(REPLACE ";" "\n" HOST_SOURCE_LIST_CONTENT "${HOST_SOURCES}")
file(GENERATE OUTPUT "${HOST_SOURCE_LIST}" CONTENT "${HOST_SOURCE_LIST_CONTENT}\n")

# Always the Release build of the program, whatever the build mode of the
# application. Its bin and obj go to the application's build folder, so this
# build writes nothing into the plugin's own folder, which may be a copy in
# the pub cache, and does not disturb a build made there for the tests.
add_custom_command(
  OUTPUT "${HOST_STAMP}"
  COMMAND "${PAPER_IO_DOTNET}" publish
    "${HOST_PROJECT_DIR}/PaperIo.Host.csproj"
    --configuration Release
    --output "${HOST_PUBLISH_DIR}"
    "-p:BaseIntermediateOutputPath=${HOST_BUILD_DIR}/obj/"
    "-p:BaseOutputPath=${HOST_BUILD_DIR}/bin/"
    --nologo
  COMMAND "${CMAKE_COMMAND}" -E touch "${HOST_STAMP}"
  DEPENDS ${HOST_SOURCES} "${HOST_SOURCE_LIST}"
  COMMENT "Building paper_io_host.exe"
  VERBATIM
)
add_custom_target(paper_io_host ALL DEPENDS "${HOST_STAMP}")

# The program and its libraries go to the folder paper_io_host next to the
# application's exe file, where lib/src/client/host_locator.dart looks for
# the program. BINARY_NAME is the application's target; Flutter's own
# generated_plugins.cmake relies on it too. A destination relative to the
# install prefix does not work: the application sets the prefix to a
# generator expression, which is only resolved in a destination.
install(DIRECTORY "${HOST_PUBLISH_DIR}/"
  DESTINATION "$<TARGET_FILE_DIR:${BINARY_NAME}>/paper_io_host"
  COMPONENT Runtime)

# Nothing of this plugin goes next to the application's exe file itself.
set(paper_io_bundled_libraries "" PARENT_SCOPE)
