# ci/tutorial.exs — the tutorial's snippets run, and say what they show (#275, #282).
#
#   MIX_ENV=test mix run --no-start ci/tutorial.exs                      # every chapter
#   MIX_ENV=test mix run --no-start ci/tutorial.exs guides/tutorial/02-sources.md
#
# The tutorial ships in the Hex docs and nothing else runs it: #274 found it crashing by
# chapter 2, every test green. This runs each chapter's `elixir` blocks in order, as a
# reader types them, and compares each result with the `#=>` comment after it.
#
# Each chapter runs in a VM of its own, so one chapter's modules never meet another's. A
# chapter's modules go in the reader's `lib/` (guides/tutorial.md), so every `defmodule`
# block of that chapter and the ones before it is compiled first, except the tests and the
# web modules, which run where they stand. Blocks share their bindings and aliases, as
# iex does. A want is compared as text first, then by value (so `~RGB"..."` equals the
# struct it prints as); a want holding `...` is reported for a reader and not judged; a
# `#=> ** (Error)` want passes when the block raises.
#
# Each block runs in a process of its own through `Macaw.Data.Bounded`, so a raise is a
# result, not a crash, and nothing is rescued. A block is judged hung only once it has
# been blocked in `receive` for the whole bound with no work done, never by elapsed time
# while it works (#280, rule 1). Chapter 10 needs Phoenix and LiveView, test-only
# dependencies here, and `MyAppWeb`, the module `mix phx.new my_app` generates, which the
# chapter assumes: a stub of the parts it uses is defined below, its endpoint started as a
# generated app starts it in test, so chapter 4 drives a LiveView with Phoenix.LiveViewTest.

defmodule Tutorial do
  @moduledoc false

  alias Macaw.Data.Bounded

  @chapters "guides/tutorial/*.md"
  @fence ~r/^([ ]*)```elixir\n(.*?)^[ ]*```/ms
  # A file the reader writes, shown whole: a `js` block whose first line names its path.
  @file_fence ~r/^([ ]*)```js\n[ ]*\/\/ (\S+)\n(.*?)^[ ]*```/ms
  # A block blocked this long in `receive` with no work done is hung.
  @idle_ms 30_000
  # No snippet comes near this; one in a loop is stopped by it.
  @reductions 5_000_000_000

  @my_app_web """
  defmodule MyAppWeb do
    @moduledoc "What `mix phx.new my_app` generates, the parts chapter 10 uses."
    def controller do
      quote do
        use Phoenix.Controller, formats: [:html, :json]
        import Plug.Conn
      end
    end

    def html do
      quote do
        use Phoenix.Component
      end
    end

    def live_view do
      quote do
        use Phoenix.LiveView
      end
    end

    defmacro __using__(which) when is_atom(which), do: apply(__MODULE__, which, [])
  end

  defmodule MyAppWeb.Endpoint do
    @moduledoc "The endpoint `mix phx.new my_app` generates, the part a LiveView test drives."
    # :my_app in a generated app; here the app whose test build this runs in.
    use Phoenix.Endpoint, otp_app: :macaw
    socket "/live", Phoenix.LiveView.Socket
  end
  """

  # What a generated app's test config holds for its endpoint, given to start_link/1.
  @endpoint_settings [
    secret_key_base: String.duplicate("tutorial-endpoint-", 4),
    live_view: [signing_salt: "tutorial-lv"],
    server: false
  ]

  def main([]) do
    script = Path.relative_to_cwd(__ENV__.file)

    results =
      for chapter <- Enum.sort(Path.wildcard(@chapters)) do
        {_out, code} =
          System.cmd("mix", ["run", "--no-start", script, chapter],
            env: [{"MIX_ENV", "test"}],
            into: IO.stream(),
            stderr_to_stdout: true
          )

        {chapter, code}
      end

    case for {chapter, code} <- results, code != 0, do: Path.basename(chapter) do
      [] ->
        IO.puts("tutorial: #{length(results)} chapters, every snippet as shown")

      failed ->
        IO.puts(
          "tutorial: #{length(failed)} of #{length(results)} chapters failed: " <>
            Enum.join(failed, ", ")
        )

        System.halt(1)
    end
  end

  # The checker checked: a chapter with one snippet of each kind, and the exact tally it
  # must give. Run in a VM of its own, as a chapter is.
  def main(["--self-test"]) do
    fence = "```"

    fixture =
      Enum.map_join(
        [
          "1 + 1\n#=> 2\n",
          "1 + 1\n#=> 3\n",
          "raise \"not shown\"\n",
          "raise ArgumentError, \"shown\"\n#=> ** (ArgumentError) shown\n",
          "Enum.to_list(1..3)\n#=> [1, ...]\n",
          "defmodule Broken do\n  def f, do: undefined_call()\nend\n"
        ],
        "\n",
        &"#{fence}elixir\n#{&1}#{fence}\n"
      )

    dir = Path.join(Mix.Project.build_path(), "tutorial_self_test")
    File.rm_rf!(dir)
    File.mkdir_p!(dir)
    path = Path.join(dir, "01-fixture.md")
    File.write!(path, fixture)

    {out, code} =
      System.cmd("mix", ["run", "--no-start", Path.relative_to_cwd(__ENV__.file), path],
        env: [{"MIX_ENV", "test"}],
        stderr_to_stdout: true
      )

    # Two ok (a right answer, a raise it shows), one not judged, and four bad: a wrong
    # answer, a raise it doesn't show, and the broken module twice, in the prelude and
    # where it stands.
    want = "== 01-fixture.md: 2 ok, 4 bad, 1 not judged; tests 0, failures 0"

    if code == 1 and String.contains?(out, want) do
      IO.puts("tutorial self-test: ok")
    else
      IO.puts("tutorial self-test FAILED (exit #{code}); wanted #{inspect(want)}, got:\n#{out}")
      System.halt(1)
    end
  end

  def main([chapter]), do: chapter |> Path.expand() |> run_chapter() |> halt()

  defp halt(%{bad: 0, exunit: %{failures: 0}}), do: :ok
  defp halt(_tally), do: System.halt(1)

  defp run_chapter(file) do
    Logger.configure(level: :none)
    # Plug.Crypto keeps its key cache in its own application, which a LiveView test signs with.
    {:ok, _} = Application.ensure_all_started([:mime, :plug_crypto])

    ExUnit.start(
      autorun: false,
      formatters: [ExUnit.CLIFormatter],
      colors: [enabled: false],
      seed: 0
    )

    # Files a chapter writes (tmp/preview, priv/static) land in the build, never the repo.
    # The directory is the reader's app: a `mix.exs` at its root, so a component's hook
    # paths resolve from it (`use Macaw.Component` reads each hook file from the root of
    # the package it is compiled in), every file this chapter and the ones before it show,
    # and the chapter evaluated as a file of it.
    dir = Path.join(Mix.Project.build_path(), "tutorial")
    File.rm_rf!(dir)
    File.mkdir_p!(dir)
    File.cd!(dir)
    File.write!("mix.exs", "# The reader's app (ci/tutorial.exs).\n")
    shown_files(file)
    Code.put_compiler_option(:ignore_module_conflict, true)
    env = Code.env_for_eval(file: Path.join(dir, Path.basename(file)))
    {:ok, _, _, _} = eval(@my_app_web, [], env)
    {:ok, _} = Module.concat(MyAppWeb, Endpoint).start_link(@endpoint_settings)

    prelude = prelude(file, env)

    tally =
      file
      |> blocks()
      |> Enum.with_index(1)
      |> Enum.reduce(%{binding: [], env: env, ok: 0, bad: prelude, elided: 0}, &block/2)

    ExUnit.Server.modules_loaded(false)
    exunit = ExUnit.run()

    IO.puts(
      "== #{Path.basename(file)}: #{tally.ok} ok, #{tally.bad} bad, #{tally.elided} not judged; " <>
        "tests #{exunit.total}, failures #{exunit.failures}"
    )

    Map.put(tally, :exunit, exunit)
  end

  # Every file this chapter and the ones before it show, written where the reader would.
  defp shown_files(file) do
    base = Path.basename(file)

    for earlier <- Enum.sort(Path.wildcard(Path.join(Path.dirname(file), "*.md"))),
        Path.basename(earlier) <= base,
        [indent, path, body] <-
          Regex.scan(@file_fence, File.read!(earlier), capture: :all_but_first) do
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, String.replace(body, ~r/^#{indent}/m, ""))
    end
  end

  defp blocks(file) do
    for [indent, body] <- Regex.scan(@fence, File.read!(file), capture: :all_but_first),
        do: String.replace(body, ~r/^#{indent}/m, "")
  end

  # Every lib module of this chapter and the ones before it, compiled first: each that
  # fails is counted bad.
  defp prelude(file, env) do
    base = Path.basename(file)

    for earlier <- Enum.sort(Path.wildcard(Path.join(Path.dirname(file), "*.md"))),
        Path.basename(earlier) <= base,
        body <- blocks(earlier),
        lib_module?(body),
        reduce: 0 do
      bad ->
        case eval(body, [], env) do
          {:ok, _, _, _} ->
            bad

          {:crash, why} ->
            IO.puts("PRELUDE #{Path.basename(earlier)}: #{head(body)}\n   #{describe(why)}")
            bad + 1
        end
    end
  end

  defp lib_module?(body) do
    String.starts_with?(String.trim_leading(body), "defmodule") and
      not String.contains?(body, ["ExUnit", "Web", "Phoenix.LiveView"])
  end

  # A block is split at each `#=>` comment: the code before it, and what it shows.
  defp block({block, i}, tally), do: segments(block) |> Enum.reduce(tally, &segment(&1, i, &2))

  defp segments(block) do
    ~r/((?:^#=>.*\n(?:^#  .*\n)*)+)/m
    |> Regex.split(block, include_captures: true)
    |> Enum.chunk_every(2, 2, [""])
    |> Enum.reject(fn [code, _want] -> String.trim(code) == "" end)
  end

  defp segment([code, want], i, tally) do
    want = want |> String.replace(~r/^#(=>)?/m, "") |> String.trim()

    case eval(code, tally.binding, tally.env) do
      {:ok, value, binding, env} ->
        tally = %{tally | binding: binding, env: env}
        shown(value, want, code, i, tally)

      {:crash, why} ->
        crashed(why, want, code, i, tally)
    end
  end

  # A raise the tutorial shows, `#=> ** (Error) ...`, is the block doing what it says.
  defp crashed({%{__exception__: true}, _stack}, "**" <> _, _code, _i, tally),
    do: %{tally | ok: tally.ok + 1}

  defp crashed(why, _want, code, i, tally) do
    IO.puts("CRASH block #{i}: #{tail(code)}\n   #{describe(why)}")
    %{tally | bad: tally.bad + 1}
  end

  defp shown(value, want, code, i, tally) do
    got = inspect(value, limit: :infinity, printable_limit: :infinity, charlists: :as_lists)

    cond do
      want == "" or flat(want) == flat(got) ->
        %{tally | ok: tally.ok + 1}

      String.contains?(want, ["...", "…"]) ->
        IO.puts(
          "NOT JUDGED block #{i}: #{tail(code)}\n   want #{String.slice(want, 0, 300)}\n   got  #{String.slice(got, 0, 300)}"
        )

        %{tally | elided: tally.elided + 1}

      same_value?(value, want, tally) ->
        %{tally | ok: tally.ok + 1}

      true ->
        IO.puts(
          "MISMATCH block #{i}: #{tail(code)}\n   want #{String.slice(want, 0, 700)}\n   got  #{String.slice(got, 0, 900)}"
        )

        %{tally | bad: tally.bad + 1}
    end
  end

  defp same_value?(value, want, tally),
    do: match?({:ok, ^value, _, _}, eval(want, tally.binding, tally.env))

  defp flat(text) do
    text |> String.replace(~r/\s+/, "") |> String.replace(",}", "}") |> String.replace(",]", "]")
  end

  # One block in a process of its own: `{:ok, value, binding, env}` or `{:crash, reason}`.
  defp eval(code, binding, env) do
    run = fn ->
      case Code.string_to_quoted(code) do
        {:ok, quoted} -> {:ok, Code.eval_quoted_with_env(quoted, binding, env)}
        {:error, why} -> {:parse, why}
      end
    end

    case Bounded.run(run, timeout: @idle_ms, reductions: @reductions) do
      {:ok, {:ok, {value, binding, env}}, _spent} -> {:ok, value, binding, env}
      {:ok, {:parse, why}, _spent} -> {:crash, {:parse, why}}
      {:down, reason} -> {:crash, reason}
      :hung -> {:crash, {:hung, "blocked #{@idle_ms} ms with no work done"}}
      {:reductions, spent} -> {:crash, {:reductions, spent}}
    end
  end

  defp describe({%{__exception__: true} = ex, _stack}),
    do: String.slice("** (#{inspect(ex.__struct__)}) #{Exception.message(ex)}", 0, 500)

  defp describe(why), do: why |> inspect() |> String.slice(0, 400)

  defp head(code), do: code |> String.trim() |> String.slice(0, 60)
  defp tail(code), do: code |> String.trim() |> String.slice(-100, 100)
end

Tutorial.main(System.argv())
