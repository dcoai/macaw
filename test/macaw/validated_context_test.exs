defmodule Macaw.ValidatedContextTest do
  # A cell's context built from the parts validation judged, never judged again (spec/06
  # §3.6, #409): `Macaw.Component.Context.validated/1` of the cell's instance, bindings and
  # schemas, which validation built, and the env, which the cells' judgment judged once.
  # The context is the one `Context.new/1` judges from the same parts. Not async: counts of
  # calls and reductions want no other test loading code.
  use ExUnit.Case, async: false
  use ExUnitProperties

  alias Macaw.{Registry, State, Surface}
  alias Macaw.Component.Context
  alias Macaw.Data.Schema
  alias Macaw.Layers.Theme
  alias Macaw.Surface.Judged
  alias Macaw.Test.{Calls, Rows, Work}

  @now ~U[2026-11-18 12:00:00Z]
  @registry Registry.new!([Macaw.Builtin])

  @schema Schema.new!(%{
            "t" => %{type: :time},
            "v" => %{type: :number, quantity: :duration, unit: "ms"},
            "host" => %{type: :category, identity: true, label: "Host"},
            "state" => %{type: :category, values: ["up", "down"], status: %{"down" => :bad}}
          })

  @rows for i <- 0..5,
            do: %{
              "t" => DateTime.add(@now, -i * 60, :second),
              "v" => i * 1.5,
              "host" => "h#{i}",
              "state" => Enum.at(["up", "down"], rem(i, 2))
            }

  @sources %{"lat" => {%Rows{rows: @rows, schema: @schema}, nil}}

  defp panes(names),
    do: for(name <- names, do: %{name: name, label: String.upcase(name), surface: "other"})

  # Each built-in's cells: one at its defaults and one at its kit fixture's settings, as
  # the built-ins' own conformance tests give them.
  defp builtins do
    [
      {"macaw.table", [source: "lat"], [%{}, %{"identity" => "host", "sort" => "v"}]},
      {"macaw.status_grid", [source: "lat", fields: %{"name" => "host", "status" => "state"}],
       [%{}]},
      {"macaw.stat", [source: "lat", fields: %{"value" => "v"}], [%{}]},
      {"macaw.meter", [source: "lat", fields: %{"value" => "v"}], [%{"max" => 10}]},
      {"macaw.record", [source: "lat"], [%{}]},
      {"macaw.feed", [source: "lat", fields: %{"t" => "t", "title" => "host"}], [%{}]},
      {"macaw.tabs", [panes: panes(["a", "b"])], [%{}, %{"label" => "Views", "open" => "a"}]},
      {"macaw.drawer", [panes: panes(["pane"])], [%{}, %{"as" => "dialog", "open" => "pane"}]},
      {"macaw.accordion", [panes: panes(["pane", "more"])], [%{}, %{"open" => "pane"}]},
      {"macaw.split", [panes: panes(["first", "second"])],
       [%{}, %{"orientation" => "vertical", "open" => "first"}]}
    ]
  end

  defp validated(title, copies) do
    cells =
      for {component, opts, fixtures} <- builtins(),
          {settings, f} <- Enum.with_index(fixtures),
          copy <- 1..copies do
        name = String.replace(component, "macaw.", "") <> "_#{f}_#{copy}"
        {component, [name: name, settings: settings] ++ opts}
      end

    {:ok, v} =
      Surface.validate(Surface.build!("ops", [cells: cells] ++ title), @registry, @sources)

    v
  end

  # The context `Context.new/1` judges from the same parts: the cell's instance, bindings
  # and schemas as validation built them, its declared size, and the judged env's mode,
  # theme, preferences, now and link builder at the cells' level.
  defp judged_context(v, name, judged, selection) do
    env = judged.env
    rendering = Map.fetch!(v.rendering, name)
    {layout, options} = v.layout
    place = Map.fetch!(v.surface.cells, name).place

    Context.new(
      [
        mode: env[:mode],
        instance: rendering.instance,
        size: layout.size(place, options, env[:width], env[:row_height]),
        heading_level: judged.level,
        theme: Keyword.get_lazy(env, :theme, &Theme.default/0),
        preferences: env[:preferences],
        now: env[:now],
        bindings: rendering.bindings,
        schemas: rendering.schemas,
        link: env[:link]
      ] ++ selection
    )
  end

  defp state(v, preferences, selection) do
    {:ok, state} = State.new(v, instances: %{viewer: "v-1", session: "visit-1"})
    given = if selection, do: Map.put(preferences, "selection", selection), else: preferences
    {:ok, state, _changed, []} = State.put(state, given)
    state
  end

  defp preferences do
    fixed_map(%{
      "zone" => member_of(["Etc/UTC", "Europe/Paris", "America/Chicago"]),
      "units" => member_of(["as_posted", "us", "metric"]),
      "shortcuts" => member_of([%{}, %{"search" => "/", "help" => false}])
    })
  end

  @tag verifies: "render-context-validated"
  property "every built-in cell's context is the one Context.new judges from the same parts" do
    check all(
            title <- member_of([[], [title: "Ops"]]),
            mode <- member_of(Macaw.Component.Mode.all()),
            level <- integer(1..6),
            theme <- member_of([:none, Theme.default(), Theme.dark(), Theme.print()]),
            width <- member_of([1200, 320, 1440.5]),
            row_height <- member_of([64, 48, 33.5]),
            links <- member_of([false, true]),
            preferences <- preferences(),
            selection <- member_of([nil, "h1", "h4"]),
            max_runs: 25
          ) do
      v = validated(title, 1)
      state = state(v, preferences, selection)

      env =
        [
          sources: @sources,
          now: @now,
          ceiling: 1_000,
          state: state,
          mode: mode,
          heading_level: level,
          width: width,
          row_height: row_height
        ] ++
          if(theme == :none, do: [], else: [theme: theme]) ++
          if(links, do: [links: [params: %{}, to: &Map.keys/1]], else: [])

      fetched = Surface.fetch(v, env)
      {:ok, cells} = Surface.cells(v, fetched, env)
      judged = Judged.judge(v, env, [:cells])

      for %{name: name, assigns: %{context: context}} <- cells do
        cell = Map.fetch!(v.cells, name)

        handed =
          if cell.declarations.isolation == :pure and context.selection != nil,
            do: [selection: context.selection],
            else: []

        assert judged_context(v, name, judged, handed) == {:ok, context}, name
      end

      # The selection reaches the cells it is handed to, so the property holds it too.
      table = Enum.find(cells, &(&1.name == "table_1_1"))
      assert table.assigns.context.selection != nil == (selection != nil)
    end
  end

  @tag verifies: "render-context-validated"
  test "building 100 cells judges the env once and no cell's context again, at a bounded cost" do
    v = validated([title: "Ops"], 7)
    names = Enum.take(v.order, 100)
    env = [sources: @sources, now: @now, ceiling: 1_000, links: [params: %{}, to: &Map.keys/1]]
    fetched = Surface.fetch(v, env)
    build = fn -> Surface.cells(v, names, fetched, env) end

    # The env's own judgment builds one context (`Macaw.Surface.Env`); the cells build
    # theirs from what was judged.
    {{:ok, cells}, judged} = Calls.count({Context, :new, 1}, build)
    assert length(cells) == 100
    assert judged == 1, "building 100 cells judged #{judged} contexts"

    {work, {:ok, _cells}} = Work.reductions(build)
    # Measured 2026-11-18: 51,322 reductions judging every cell's context with
    # Context.new/1, 36,726 building each with Context.validated/1; the bound is about
    # twice it. The count of contexts judged above is what tells the two apart.
    assert work <= 75_000, "building 100 cells cost #{work} reductions"
  end
end
