defmodule Macaw.ContainerWorkTest do
  # Rendering a page's containers (spec/05 §5.2, #414): each surface and pane found by the
  # page's index, the env judged once per surface with no readers built and dropped, what
  # a container module exports read at validation, and a pane's initial state built once.
  # Not async: counts of calls and reductions want no other test loading code.
  use ExUnit.Case, async: false

  alias Macaw.{Container, Page, Registry, Surface}
  alias Macaw.Data.Schema
  alias Macaw.Test.{Calls, Rows, Work}

  @registry Registry.new!([Macaw.Builtin, Macaw.Test.TemplatePackage])
  @now ~U[2026-11-18 12:00:00Z]
  @schema Schema.new!(%{"host" => %{type: :category, identity: true}, "n" => %{type: :number}})

  defp sources,
    do: %{"services" => {%Rows{schema: @schema, rows: [%{"host" => "api", "n" => 1}]}, nil}}

  defp table(name, caption),
    do:
      Surface.build!(name,
        cells: [{"macaw.table", source: "services", settings: %{"caption" => caption}}]
      )

  # A page of 20 surfaces: `home`, with 5 containers (tabs, an accordion, a split, a
  # drawer and tabs again) of 9 panes, the panes, and 10 more in its main region.
  defp page do
    containers =
      for {{module, n}, i} <-
            Enum.with_index([
              {"macaw.tabs", 2},
              {"macaw.accordion", 2},
              {"macaw.split", 2},
              {"macaw.drawer", 1},
              {"macaw.tabs", 2}
            ]) do
        panes = for p <- 1..n, do: %{name: "p#{p}", label: "P#{p}", surface: "pane_#{i}_#{p}"}
        {module, name: "c#{i}", panes: panes, place: %{x: 0, y: i, w: 12, h: 1}}
      end

    home = Surface.build!("home", cells: containers)

    panes =
      for {_module, opts} <- containers,
          %{surface: name} <- opts[:panes],
          into: %{},
          do: {name, table(name, name)}

    others = for i <- 1..10, into: %{}, do: {"other_#{i}", table("other_#{i}", "Other #{i}")}

    {:ok, page} =
      Page.new(
        name: "home",
        path: "/",
        title: "Home",
        h1: "Home",
        template: ["site"],
        regions: %{"main" => ["home" | Enum.map(1..10, &"other_#{&1}")]}
      )

    surfaces = panes |> Map.merge(others) |> Map.put("home", home)
    {:ok, v} = Page.validate(page, @registry, surfaces: surfaces, sources: sources())
    v
  end

  @tag verifies: "containers-render-indexed"
  test "a page of 20 surfaces renders its containers by index, judging each surface once" do
    v = page()
    assert length(Page.surfaces(v)) == 20
    env = [sources: sources(), now: @now, ceiling: 100]
    run = fn -> Container.render(v, "home", env) end
    count = fn mfa -> elem(Calls.count(mfa, run), 1) end

    assert count.({Enum, :find, 2}) == 0, "a surface or a pane was searched for"
    assert count.({Container, :exported?, 3}) == 0, "a container's exports were read"
    assert count.({Surface, :readers, 2}) == 0, "readers were built and dropped"
    assert count.({Macaw.State, :new, 2}) == 0, "a pane's initial state was built again"
    # One judgment of the env for each surface rendered: home and its 4 shown panes.
    assert count.({Macaw.Surface.Env, :duplicate_faults, 1}) == 5

    {work, {:ok, _html}} = Work.reductions(run)
    # Measured 2026-11-18: 51,420 reductions finding by search and judging each surface four
    # times, 37,538 by index and once; the bound is about twice it.
    assert work <= 75_000, "the page's containers cost #{work} reductions"
  end

  @tag verifies: "containers-render-indexed"
  test "the page's containers render the bytes they did, in every mode" do
    v = page()
    env = [sources: sources(), now: @now, ceiling: 100]

    digests =
      for mode <- [:socketless, :live, :print, :neutral] do
        {:ok, html} = Container.render(v, "home", env ++ [mode: mode])
        digest = :crypto.hash(:sha256, Phoenix.HTML.safe_to_string(html))
        {mode, Base.encode16(digest, case: :lower)}
      end

    # Written from the code before #414.
    assert digests == [
             socketless: "cb4ddcd0a7b9581e3a3aaeff2ad4f3b29b4296bfa3219b70d83e67b5f47c0ffe",
             live: "cb4ddcd0a7b9581e3a3aaeff2ad4f3b29b4296bfa3219b70d83e67b5f47c0ffe",
             print: "28758115fff887120f44a7e885a56e4db251f29aa2a20bd3731c68f2eec3fa39",
             neutral: "28758115fff887120f44a7e885a56e4db251f29aa2a20bd3731c68f2eec3fa39"
           ]
  end
end
