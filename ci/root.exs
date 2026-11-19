# root.exs — the repository's top level holds only what it should (#445).
#
#   elixir ci/root.exs              # checks . against the allowlist below and .gitignore
#   elixir ci/root.exs DIR          # checks DIR
#   elixir ci/root.exs --self-test  # plants a stray entry and an ignored one, expects one caught
#
# A stray file at the root ships in every checkout, and the package's `files:` keeps it out
# of Hex, so no build or publish notices it: #440 tracked five empty files named after
# surfex review notes, written by a shell redirect that a broken quote let through. Every
# top-level entry is either named below, with what it is, or matched by .gitignore (built
# or local, never tracked). The image CI runs in has no git, so this reads the directory.
# A new top-level entry is added here, in the same change that adds it.

defmodule Root do
  @allowed %{
    ".devcontainer" => "the dev container (#328)",
    ".formatter.exs" => "the formatter's settings",
    ".gitattributes" => "git's attributes",
    ".gitignore" => "what git ignores",
    ".gitlab-ci.yml" => "the pipeline",
    ".surfex" => "surfex's relation log",
    ".surfex.exs" => "surfex's settings",
    "CHANGELOG.md" => "the changelog",
    "LICENSE" => "the license",
    "README.md" => "the readme",
    "RELEASING.md" => "how a release is made",
    "brand" => "the logo and brand assets",
    "ci" => "the CI scripts",
    "design" => "design notes",
    "guides" => "the tutorial",
    "lib" => "the code",
    "mix.exs" => "the project",
    "mix.lock" => "the locked dependencies",
    "scripts" => "the group's shared scripts (depdep)",
    "spec" => "the specification",
    "test" => "the tests"
  }

  def main(["--self-test"]), do: self_test()
  def main([dir]), do: report(check(dir, @allowed))
  def main([]), do: main(["."])

  # The entries neither allowed nor ignored, and the allowed names no longer present.
  def check(dir, allowed) do
    ignored = dir |> Path.join(".gitignore") |> ignore_patterns()
    entries = dir |> File.ls!() |> Enum.reject(&(&1 == ".git")) |> Enum.sort()

    %{
      entries: length(entries),
      stray: for(e <- entries, not Map.has_key?(allowed, e), not ignored?(e, ignored), do: e),
      missing: for({name, _what} <- allowed, name not in entries, do: name) |> Enum.sort()
    }
  end

  # .gitignore's patterns that can match a top-level entry, as regexes: a name or glob
  # without a slash inside (`erl_crash.dump`, `*.ez`), or one anchored at the root
  # (`/_build/`). Negations and nested paths can't make a top-level entry ignored here.
  defp ignore_patterns(path) do
    case File.read(path) do
      {:ok, text} ->
        for line <- String.split(text, "\n"),
            line = String.trim(line),
            line != "" and not String.starts_with?(line, ["#", "!"]),
            name = line |> String.trim_leading("/") |> String.trim_trailing("/"),
            not String.contains?(name, "/"),
            do: glob(name)

      {:error, :enoent} ->
        []
    end
  end

  defp glob(name) do
    source =
      name
      |> Regex.escape()
      |> String.replace("\\*", "[^/]*")
      |> String.replace("\\?", "[^/]")

    Regex.compile!("\\A" <> source <> "\\z")
  end

  defp ignored?(entry, patterns), do: Enum.any?(patterns, &Regex.match?(&1, entry))

  defp report(%{stray: [], missing: [], entries: n}) do
    IO.puts("root OK: #{n} top-level entries, each allowed or ignored")
  end

  defp report(%{stray: stray, missing: missing}) do
    for e <- stray,
        do: IO.puts("root: #{inspect(e)} is neither allowed in ci/root.exs nor ignored")

    for m <- missing, do: IO.puts("root: #{inspect(m)} is allowed in ci/root.exs but absent")
    System.halt(1)
  end

  defp self_test do
    dir = Path.join(System.tmp_dir!(), "root-self-test-#{System.unique_integer([:positive])}")
    File.mkdir_p!(Path.join(dir, "lib"))
    File.write!(Path.join(dir, "mix.exs"), "")
    File.write!(Path.join(dir, ".gitignore"), "/_build/\nerl_crash.dump\n*.ez\n")
    File.mkdir_p!(Path.join(dir, "_build"))
    File.write!(Path.join(dir, "erl_crash.dump"), "")
    File.write!(Path.join(dir, "x.ez"), "")
    File.write!(Path.join(dir, "reviewed #440: a note,"), "")

    allowed = %{
      "lib" => "code",
      "mix.exs" => "project",
      ".gitignore" => "ignores",
      "spec" => "spec"
    }

    result = check(dir, allowed)
    File.rm_rf!(dir)

    expected = %{entries: 7, stray: ["reviewed #440: a note,"], missing: ["spec"]}

    if result == expected do
      IO.puts("root self-test OK: the stray entry and the absent one caught, ignored ones passed")
    else
      IO.puts("root self-test FAILED: #{inspect(result)}, expected #{inspect(expected)}")
      System.halt(1)
    end
  end
end

Root.main(System.argv())
