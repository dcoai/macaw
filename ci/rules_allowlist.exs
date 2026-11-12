# The uses of a call spec/00 §4.4 bans that macaw keeps, read by ci/rules.exs (#280, #312).
# Each entry names the file, the call, how many sites it allows, and why:
#
#   %{file: "test/x_test.exs", call: "Process.sleep", count: 1, reason: "..."}
#
# More or fewer sites than `count` fail the check, so the list shrinks as uses are
# removed. The lib/ entries are removals waiting on their proposal (#316).
[
  %{
    file: "lib/macaw/registry.ex",
    call: "Application.get_env",
    count: 2,
    reason:
      "Registry.default/0 reads the configured packages and layouts (rule 3); its removal, breaking for a host that configures them, is #316's proposal"
  },
  %{
    file: "lib/macaw/surface.ex",
    call: "Application.get_env",
    count: 1,
    reason:
      "Surface.show/2's ceiling falls back to config :macaw, :ceiling when env leaves it out (rule 3); its removal is #316's proposal"
  },
  %{
    file: "test/support/sources.ex",
    call: "Process.sleep",
    count: 1,
    reason:
      "the :hang fixture source never answers: sleeping forever is the hang a fetch's timeout is tested against (#279), not a wait on time"
  }
]
