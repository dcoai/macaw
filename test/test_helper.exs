ExUnit.start(formatters: [ExUnit.CLIFormatter, Surfex.ExUnitFormatter])

# The test endpoint, started once, its settings given here and none in the application
# environment (Macaw.Test.Endpoint, #293). Phoenix logs that it found no configuration for
# it there, which is the point: that one expected line is captured, not printed.
{{:ok, _}, _log} =
  ExUnit.CaptureLog.with_log(fn ->
    Macaw.Test.Endpoint.start_link(Macaw.Test.Endpoint.settings())
  end)
