# The uses of a call spec/00 §4.4 bans that macaw keeps, read by ci/rules.exs (#280, #312).
# Each entry names the file, the call, how many sites it allows, and why:
#
#   %{file: "test/x_test.exs", call: "Process.sleep", count: 1, reason: "..."}
#
# More or fewer sites than `count` fail the check, so the list shrinks as uses are
# removed. lib/ reads no application environment (#319, #325).
[
  %{
    file: "test/support/sources.ex",
    call: "Process.sleep",
    count: 1,
    reason:
      "the :hang fixture source never answers: sleeping forever is the hang a fetch's timeout is tested against (#279), not a wait on time"
  }
]
