defmodule Macaw.SpecVersionsTest do
  # A spec names the libraries it builds on, never their versions (#297): versions live in
  # mix.exs and the CHANGELOG, and a version in a spec goes stale with the next release. A
  # document format's own version and an external standard's name are not library versions.
  use ExUnit.Case, async: true

  @version ~r/\bv\d+\.\d+(\.\d+)?\b|\b(macaw[a-z_]*|Elixir|Erlang|OTP|Phoenix|LiveView)`?\s+v?\d+\.\d+|~>\s*\d/

  test "no spec file names a library version" do
    found =
      for path <- Path.wildcard("spec/*.md"),
          {line, n} <- path |> File.read!() |> String.split("\n") |> Enum.with_index(1),
          match <- Regex.scan(@version, line) |> Enum.map(&hd/1),
          do: "#{path}:#{n}: #{match}"

    assert found == [], "library versions in the spec:\n" <> Enum.join(found, "\n")
  end
end
