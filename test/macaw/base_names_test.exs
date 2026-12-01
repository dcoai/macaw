defmodule Macaw.BaseNamesTest do
  # What every Macaw package shares is macaw_base's (dco-tek/macaw/macaw#478 step 3, #485,
  # #486, spec/00 §4): names, vocabularies, faults, version lines, the digest and optional
  # callbacks moved out of macaw_layers, and the document's digest and encoding are
  # `Macaw.Base.Encoding`'s. Units moved out of macaw_data to macaw_units, and presentation
  # to macaw_format (#478 steps 4 and 5, #487, #489). No file of the core names them where
  # they were.
  use ExUnit.Case, async: true

  @moved "(Names|Vocabulary|Fault|Version|Digest|Callback)"
  @moved_from_data "(Unit|Quantity|Format)"

  @old [
    # layers' Fault by its full name, and the like.
    Regex.compile!("Macaw\\.Layers\\.#{@moved}\\b"),
    # layers' Fault among an alias's braces, and the like.
    Regex.compile!("Macaw\\.Layers\\.\\{[^}]*\\b#{@moved}\\b"),
    # The layers document's digest and encoding.
    ~r/Layers\.Document\.(digest|encode|encoding_version)\b/,
    # data's Unit, Quantity and Format by their full names, their inner modules too.
    Regex.compile!("Macaw\\.Data\\.#{@moved_from_data}\\b"),
    # data's Unit, Quantity and Format among an alias's braces.
    Regex.compile!("Macaw\\.Data\\.\\{[^}]*\\b#{@moved_from_data}\\b")
  ]

  @tag verifies: "base-names-moved"
  test "no file of lib/ or test/ names what moved to macaw_base, macaw_units or macaw_format by its old name" do
    found =
      for path <- Path.wildcard("{lib,test}/**/*.{ex,exs,heex}"),
          {line, n} <- path |> File.read!() |> String.split("\n") |> Enum.with_index(1),
          Enum.any?(@old, &Regex.match?(&1, line)),
          do: "#{path}:#{n}: #{String.trim(line)}"

    assert found == [], "old names of moved modules:\n" <> Enum.join(found, "\n")
  end
end
