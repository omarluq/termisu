# Entry point for code coverage analysis.
#
# Run via bin/hace coverage so the native E2E binaries are built first.
# Do not import spec/fixtures: those programs execute at top level.
require "./spec/termisu_spec"
require "./spec/termisu/**"
require "./spec/e2e/**"
