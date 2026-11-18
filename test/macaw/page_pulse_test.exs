defmodule Macaw.PagePulseTest do
  # Ranked pulses across a page's surfaces (spec/03 §6.3): a change marks its readers, a
  # pulse follows a debounce, each node runs once in rank order, an unchanged result stops,
  # a hidden surface computes, and a pulse costs what changed.
  use ExUnit.Case, async: true

  alias Macaw.{Page, Registry, State, Surface}
  alias Macaw.Data.{Derived, Event, Schema}
  alias Macaw.Page.Pulse
  alias Macaw.Test.Rows

  @registry Registry.new!([Macaw.Builtin, Macaw.Test.BoardPackage])
  @params %{"service" => %{type: :category, default: "api"}}
  @sources %{"services" => {%Rows{params: @params}, nil}}
  @time ~U[2026-11-18 12:00:00Z]

  defp health do
    Surface.build!("health",
      state: %{"filter" => %{type: :category}, "note" => %{type: :text}},
      exports: %{"service" => "filter", "sel" => "selection"},
      cells: [
        %{
          name: "t",
          component: "macaw.table",
          source: "services",
          actions: [
            %{on: "sort", set: "filter", value: {:event, [:value, "sort"]}},
            %{on: "sort", set: "note", value: {:event, [:value, "order"]}}
          ]
        }
      ]
    )
  end

  defp reader(name) do
    Surface.build!(name,
      state: %{"service" => %{type: :category, from: {:export, "health", "service"}}},
      cells: [
        %{
          name: "n",
          component: "macaw.table",
          source: "services",
          params: %{"service" => {:state, "service"}}
        }
      ]
    )
  end

  defp filler(i),
    do:
      Surface.build!("f#{i}", cells: [%{name: "t", component: "macaw.table", source: "services"}])

  defp busy do
    Derived.new!(
      id: :busy,
      from: [{{:source, "health.service"}, nil}],
      schema: Schema.new!(%{n: %{type: :number}}),
      elixir:
        "fn inputs -> [%{n: inputs |> Enum.flat_map(fn {_k, rows} -> rows end) |> Enum.count()}] end"
    )
  end

  defp pulse(regions, surfaces, more, opts) do
    {:ok, page} =
      Page.new(name: "p", path: "/p", title: "P", h1: "P", template: ["flat"], regions: regions)

    {:ok, validated} =
      Page.validate(
        page,
        @registry,
        Keyword.merge([surfaces: Map.new(surfaces, &{&1.name, &1}), sources: @sources], more)
      )

    states =
      for {_region, vs} <- validated.regions, v <- vs, into: %{} do
        {:ok, state} = State.new(v)
        {v.surface.name, state}
      end

    {validated, states, Pulse.new(validated, states, opts)}
  end

  defp page_of_three do
    pulse(
      %{"main" => ["health"], "sidebar" => ["notes", "drawer"]},
      [health(), reader("notes"), reader("drawer")],
      [derived: %{"busy" => busy()}],
      debounce: 250
    )
  end

  defp event(sort, order \\ "asc") do
    {:ok, event} =
      Event.new(
        name: "sort",
        instance: "health-t",
        value: %{"sort" => sort, "order" => order},
        initiator: :visitor,
        time: @time
      )

    event
  end

  defp value(pulse, surface, name), do: State.get(Pulse.states(pulse)[surface], name)

  @tag verifies: "dag-pulse"
  test "a pulse runs each marked node once in rank order, after its debounce" do
    {_validated, _states, {:ok, pulse}} = page_of_three()
    assert Pulse.due(pulse) == nil
    assert value(pulse, "notes", "service") == {:ok, nil}

    assert {:ok, pulse, ["filter", "note"]} = Pulse.apply(pulse, "health", event("api"), 1_000)
    assert Pulse.due(pulse) == 1_250
    assert {^pulse, %{states: states, derived: []}} = Pulse.run(pulse, 1_100)
    assert states == %{}

    {pulse, changed} = Pulse.run(pulse, 1_250)

    assert Pulse.last(pulse) == [
             {:state, "health", "filter"},
             {:state, "health", "note"},
             {:export, "health", "service"},
             {:state, "drawer", "service"},
             {:state, "notes", "service"},
             {:derived, "busy"}
           ]

    assert changed.states == %{
             "health" => ["filter", "note"],
             "notes" => ["service"],
             "drawer" => ["service"]
           }

    assert changed.derived == ["busy"]
    assert value(pulse, "notes", "service") == {:ok, "api"}
    assert Pulse.due(pulse) == nil

    runs = Pulse.runs(pulse)
    assert runs[{:export, "health", "service"}] == 2
    assert runs[{:state, "notes", "service"}] == 2
    assert runs[{:derived, "busy"}] == 2
  end

  @tag verifies: "dag-pulse"
  test "an export whose value doesn't change stops the pulse there" do
    {_validated, _states, {:ok, pulse}} = page_of_three()
    {:ok, pulse, _} = Pulse.apply(pulse, "health", event("api"), 0)
    {pulse, _changed} = Pulse.run(pulse, 250)

    {:ok, pulse, ["filter"]} = Pulse.apply(pulse, "health", event("db"), 1_000)
    {:ok, pulse, ["filter"]} = Pulse.apply(pulse, "health", event("api"), 1_010)
    {pulse, changed} = Pulse.run(pulse, 1_250)

    assert Pulse.last(pulse) == [{:state, "health", "filter"}, {:export, "health", "service"}]
    assert changed.states == %{"health" => ["filter"]}
    assert changed.derived == []
  end

  @tag verifies: "dag-pulse"
  test "bad states, opts, surfaces and a derived input of a standard export are faults by path" do
    {validated, states, {:ok, _pulse}} = page_of_three()

    assert {:error, [{[:states], {:type, :map}}]} = Pulse.new(validated, [])

    assert {:error, faults} =
             Pulse.new(
               validated,
               states
               |> Map.delete("notes")
               |> Map.put("drawer", states["health"])
               |> Map.put("x", 1),
               debounce: -1,
               now: 1.5,
               speed: 2
             )

    assert {[:states, "notes"], :required} in faults
    assert {[:states, "drawer"], {:type, :state}} in faults
    assert {[:states, "x"], {:unknown_surface, "x"}} in faults
    assert {[:debounce], {:type, :non_neg_integer}} in faults
    assert {[:now], {:type, :integer}} in faults
    assert {[:speed], :unknown_key} in faults
    assert {:error, [{[], {:type, :keyword}}]} = Pulse.new(validated, states, :fast)

    {:ok, page} =
      Page.new(
        name: "p",
        path: "/p",
        title: "P",
        h1: "P",
        template: ["flat"],
        regions: %{"main" => ["health"]}
      )

    picked =
      Derived.new!(
        id: :picked,
        from: [{{:source, "health.sel"}, nil}],
        schema: Schema.new!(%{n: %{type: :number}}),
        elixir: "fn _inputs -> [] end"
      )

    assert {:error, [{[:derived, "picked", :from, 0], {:standard_export, "health", "sel"}}]} =
             Page.validate(page, @registry,
               surfaces: %{"health" => health()},
               sources: @sources,
               derived: %{"picked" => picked}
             )

    {:ok, pulse} = Pulse.new(validated, states)

    assert {:error, [{[:surface], {:unknown_surface, "x"}}]} =
             Pulse.apply(pulse, "x", event("a"), 0)

    assert {:error, [{[:surface], {:unknown_surface, "x"}}]} = Pulse.put(pulse, "x", %{}, 0)
  end

  @tag verifies: "dag-pulse"
  test "values put from an owner and a feed's deliveries mark their readers" do
    {_validated, _states, {:ok, pulse}} = page_of_three()
    assert {:ok, pulse, ["filter"], []} = Pulse.put(pulse, "health", %{"filter" => "db"}, 0)
    {pulse, changed} = Pulse.run(pulse, 250)
    assert changed.states["notes"] == ["service"]
    assert value(pulse, "drawer", "service") == {:ok, "db"}

    pulse = Pulse.deliver(pulse, %{}, %{}, 500)
    assert Pulse.due(pulse) == 750
    {pulse, _changed} = Pulse.run(pulse, 750)
    assert Pulse.last(pulse) == []
  end

  @tag verifies: "dag-pulse-hidden"
  test "a surface no host renders still computes its mirror and the derived source it feeds" do
    {_validated, _states, {:ok, pulse}} = page_of_three()
    {:ok, pulse, _} = Pulse.apply(pulse, "health", event("db"), 0)
    {pulse, _changed} = Pulse.run(pulse, 250)

    assert value(pulse, "drawer", "service") == {:ok, "db"}
    {output, nil} = Pulse.sources(pulse, %{})["busy"]
    assert Macaw.Data.Delivery.rows!(output.delivery) == [%{"n" => 1}]
    assert Pulse.sources(pulse, %{"services" => :kept})["services"] == :kept
  end

  @tag verifies: "dag-pulse-provenance"
  test "provenance of a pulse traces a cell's value back with each edge's value now" do
    {_validated, _states, {:ok, pulse}} = page_of_three()
    {:ok, pulse, _} = Pulse.apply(pulse, "health", event("api"), 0)
    {pulse, _changed} = Pulse.run(pulse, 250)

    assert {:ok, edges} = Pulse.provenance(pulse, {:cell, "notes", "n"})
    values = Map.new(edges, &{{&1.from, &1.to}, &1.value})
    assert values[{{:state, "health", "filter"}, {:export, "health", "service"}}] == "api"
    assert values[{{:export, "health", "service"}, {:state, "notes", "service"}}] == "api"
    assert values[{{:state, "notes", "service"}, {:cell, "notes", "n"}}] == "api"
    assert Pulse.provenance(pulse, {:feed, "nothing"}) == :error
  end

  # One event reaching one mirror, its reductions: apply and run.
  defp cost(fillers) do
    surfaces = [health(), reader("notes") | Enum.map(1..fillers//1, &filler/1)]
    regions = %{"main" => Enum.map(surfaces, & &1.name)}
    {_validated, _states, {:ok, pulse}} = pulse(regions, surfaces, [], debounce: 0)
    event = event("api")

    {:reductions, before} = :erlang.process_info(self(), :reductions)
    {:ok, pulse, _} = Pulse.apply(pulse, "health", event, 0)
    {pulse, _changed} = Pulse.run(pulse, 0)
    {:reductions, later} = :erlang.process_info(self(), :reductions)

    assert value(pulse, "notes", "service") == {:ok, "api"}
    later - before
  end

  @tag verifies: "dag-pulse-cost"
  test "a pulse reaching one mirror costs the same on two surfaces and two hundred" do
    small = Enum.min(for _ <- 1..3, do: cost(0))
    large = Enum.min(for _ <- 1..3, do: cost(198))

    assert large <= small * 1.25 + 200, "#{small} reductions on 2 surfaces, #{large} on 200"
    assert small < 20_000
  end
end
