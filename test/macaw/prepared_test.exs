defmodule Macaw.PreparedTest do
  # A cell's prepared data (spec/06 §3.6, #411; macaw_component spec/02 §1.1): its
  # component's prepare/2, run when the surface is validated and kept with the cell's
  # rendering data, reaches every render as `prepared`, and a render whose settings or
  # stable context fields differ from those it was prepared with prepares again. The stat
  # and the meter build their number format there, so a render builds none. Not async: a
  # count of calls and reductions wants no other test loading or purging code.
  use ExUnit.Case, async: false
  use ExUnitProperties

  alias Macaw.{Component, Registry, State, Surface}
  alias Macaw.Builtin.{Meter, Stat}
  alias Macaw.Data.{Delivery, Schema}
  alias Macaw.Layers.Theme
  alias Macaw.Test.{Calls, Renders, Rows, Work}

  @now ~U[2026-11-18 12:00:00Z]
  @registry Registry.new!([Macaw.Builtin, Macaw.Test.PreparesPackage])

  @schema Schema.new!(%{
            "t" => %{type: :time},
            "v" => %{type: :number, quantity: :duration, unit: "ms"},
            "b" => %{type: :number, unit: "By"}
          })

  @rows for i <- 0..5,
            do: %{"t" => DateTime.add(@now, -i * 60, :second), "v" => i * 1.5, "b" => i * 2048}

  @sources %{"lat" => {%Rows{rows: @rows, schema: @schema}, nil}}

  defp validated do
    cells = [
      {"macaw.stat", name: "s", source: "lat", fields: %{"value" => "v"}},
      {"macaw.stat",
       name: "r",
       source: "lat",
       fields: %{"value" => "b"},
       settings: %{"reduce" => {:state, "reduce"}, "format" => ",.1f"}},
      {"macaw.meter",
       name: "m", source: "lat", fields: %{"value" => "v"}, settings: %{"max" => 10}},
      {"macaw.table", name: "t", source: "lat"},
      {"test.prepares", name: "p", settings: %{"text" => {:state, "text"}}}
    ]

    state = %{
      "reduce" => %{type: :category, values: Macaw.Builtin.Reading.reduces(), initial: "mean"},
      "text" => %{type: :text, initial: "hello"}
    }

    {:ok, v} =
      Surface.validate(Surface.build!("ops", cells: cells, state: state), @registry, @sources)

    v
  end

  defp state(v, given) do
    {:ok, state} = State.new(v, instances: %{viewer: "v-1", session: "visit-1"})
    {:ok, state, _changed, []} = State.put(state, given)
    state
  end

  defp cells(v, env) do
    fetched = Surface.fetch(v, [sources: @sources, now: @now, ceiling: 1_000] ++ env)
    {:ok, cells} = Surface.cells(v, fetched, [now: @now] ++ env)
    cells
  end

  @tag verifies: "render-prepared"
  test "validation prepares each cell once, and a render with its defaults receives that data" do
    v = validated()

    for name <- v.order do
      cell = Map.fetch!(v.cells, name)
      rendering = Map.fetch!(v.rendering, name)

      assert {^name, {settings, _stable, data}} = {name, Map.get(rendering, :prepared)}

      assert {:ok, ^data} = Component.prepare(cell.module, settings, context(v, name))
    end

    assert {_settings, _stable, {"HELLO", 2}} = Map.get(v.rendering["p"], :prepared)
    assert {_settings, _stable, nil} = Map.get(v.rendering["t"], :prepared)

    # Rendered with the env's defaults, no cell prepares again, and each receives the data
    # validation kept.
    {cells, calls} = Calls.count({Component, :prepare, 3}, fn -> cells(v, []) end)
    assert calls == 0, "a render with the defaults prepared #{calls} times"

    for %{name: name, assigns: assigns} <- cells,
        do: assert(assigns.prepared == elem(Map.get(v.rendering[name], :prepared), 2))
  end

  # A cell's context as validation prepares it: the env's defaults and the initial state.
  defp context(v, name) do
    %Macaw.Surface.Judged{env: env, level: level} =
      Macaw.Surface.Judged.judge(v, [now: @now], [:cells])

    Macaw.Surface.Cells.context(v, name, env, level)
  end

  @tag verifies: "render-prepared"
  property "every cell's prepared data is what its own settings and context prepare" do
    v = validated()

    check all(
            title_level <- integer(1..6),
            theme <- member_of([:none, Theme.default(), Theme.dark()]),
            units <- member_of(["as_posted", "us", "metric"]),
            reduce <- member_of(["mean", "max", "count"]),
            text <- member_of(["hello", "a <b>"]),
            mode <- member_of([:socketless, :live, :print]),
            max_runs: 25
          ) do
      state = state(v, %{"units" => units, "reduce" => reduce, "text" => text})
      env = [state: state, heading_level: title_level, mode: mode]
      env = if theme == :none, do: env, else: [theme: theme] ++ env

      for %{name: name, module: module, assigns: assigns} <- cells(v, env) do
        assert {:ok, assigns.prepared} ==
                 Component.prepare(module, assigns.settings, assigns.context),
               "#{name}'s prepared data isn't its own settings' and context's"
      end
    end
  end

  @tag verifies: "render-prepared"
  test "a component's prepare faults are its surface's validation faults, at the cell" do
    cells = [{"test.prepares", name: "p", settings: %{"text" => "bad"}}]

    assert Surface.validate(Surface.build!("ops", cells: cells), @registry, %{}) ==
             {:error, [{[:cells, "p", "text"], :not_prepared}]}

    # Prepared again at a render, its faults are the cell's.
    state = %{"text" => %{type: :text, initial: "fine"}}
    cells = [{"test.prepares", name: "p", settings: %{"text" => {:state, "text"}}}]
    {:ok, v} = Surface.validate(Surface.build!("ops", cells: cells, state: state), @registry, %{})
    bad = state(v, %{"text" => "bad"})
    fetched = %{"p" => %{deliveries: %{}, drawn: :live}}

    assert Surface.cells(v, fetched, now: @now, state: bad) ==
             {:error, [{[:cells, "p", "text"], :not_prepared}]}
  end

  # A stat's and a meter's assigns over the rows, as a host builds them: prepared.
  defp assigns(module, settings) do
    rows = for i <- 1..20, do: %{"v" => i * 1.5, "t" => DateTime.add(@now, -i, :second)}
    table = Macaw.Data.Table.from!(rows, types: %{"v" => :number, "t" => :time})

    Renders.assigns(module,
      settings: settings,
      mode: :live,
      bindings: %{"rows" => %{"value" => "v", "t" => "t"}},
      schemas: %{"rows" => @schema},
      deliveries: %{"rows" => Delivery.new!(table, served: [ordered: :source])}
    )
  end

  @tag verifies: "stat-prepared"
  test "the stat and the meter render with their prepared format, building none, the same bytes" do
    for {module, settings, bound} <- [
          {Stat, %{"reduce" => "latest", "digits" => "2"}, 650},
          {Stat, %{"reduce" => "mean", "format" => ",.1f"}, 5_200},
          {Meter, %{"reduce" => "latest", "max" => 100}, 750}
        ] do
      prepared = assigns(module, settings)
      unprepared = %{prepared | prepared: nil}
      run = fn a -> fn -> module.render(:content, a) |> Phoenix.HTML.safe_to_string() end end

      {with_data, html} = Work.reductions(run.(prepared))
      {without, ^html} = Work.reductions(run.(unprepared))

      # Counted 2026-11-18 (#411): the stat at latest 586 reductions prepared, 1,340
      # building its format; at mean with a format 4,761 and 6,077; the meter 659 and
      # 1,417. Each bound is about 1.1 times the prepared count.
      label = "#{inspect(module)} #{inspect(settings)}"
      assert with_data <= bound, "#{label}: #{with_data} reductions prepared"

      assert without - with_data >= 600,
             "#{label}: #{with_data} prepared, #{without} building its format"
    end
  end
end
