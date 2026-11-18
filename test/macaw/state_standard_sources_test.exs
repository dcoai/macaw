defmodule Macaw.StateStandardSourcesTest do
  # The standard sources that waited (spec/03 §1.7): variables, the viewer's preferences,
  # `window`'s reset, and a page param's initial value in each held scope.
  use ExUnit.Case, async: true

  alias Macaw.{Registry, State, Surface}
  alias Macaw.Data.Event
  alias Macaw.State.Persistence.Url

  @now ~U[2026-11-18 12:00:00Z]
  @registry Registry.new!([Macaw.Builtin, Macaw.Test.StatePackage])
  @sources %{"services" => {%Macaw.Test.Rows{}, nil}}

  defp event(instance, name, value) do
    {:ok, event} =
      Event.new(name: name, instance: instance, value: value, initiator: :visitor, time: @now)

    event
  end

  # A table whose sort event sets `set` from its value's `sort` key.
  defp surface(opts, set) do
    Surface.build!(
      "status",
      opts ++
        [
          cells: [
            {"macaw.table",
             name: "services",
             source: "services",
             actions: [%{on: "sort", set: set, value: {:event, [:value, "sort"]}}]}
          ]
        ]
    )
  end

  @tag verifies: "variables-held"
  test "a variable is a state source typed as its parameter, its default the initial value" do
    variables = %{
      "bins" => %{type: :number, default: 20, doc: "histogram bins"},
      "agg" => %{type: :category, values: ["max", "mean"], default: "mean"},
      "host" => %{type: :category, values_from: "services.host"}
    }

    surface = surface([variables: variables], "agg")
    assert surface.variables["bins"] == %{type: :number, default: 20, doc: "histogram bins"}

    {:ok, validated} = Surface.validate(surface, @registry, @sources)

    assert %State.Source{
             type: :category,
             values: ["max", "mean"],
             initial: "mean",
             scope: :surface
           } =
             validated.state["agg"]

    assert validated.state["host"].values_from == "services.host"
    {:ok, state} = State.new(validated)
    assert State.get(state, "bins") == {:ok, 20} and State.get(state, "host") == {:ok, nil}

    # A control writes it through a cell action, judged by its parameter's values.
    assert {:ok, next, ["agg"]} =
             State.apply(state, event("status-services", "sort", %{"sort" => "max"}))

    assert State.get(next, "agg") == {:ok, "max"}

    assert State.apply(state, event("status-services", "sort", %{"sort" => "sum"})) ==
             {:error, [{[:state, "agg"], {:not_allowed, "sum"}}]}

    # A component reads it through a bound parameter.
    bound =
      Surface.build!("bound",
        variables: %{"order" => %{type: :category, values: ["asc", "desc"], default: "desc"}},
        cells: [{"macaw.table", source: "services", settings: %{"order" => {:state, "order"}}}]
      )

    assert {:ok, v} = Surface.validate(bound, @registry, @sources)
    assert v.cells["table_services"].bound["order"] == "order"

    # It round-trips, written only when there is one.
    assert Surface.from_map(Surface.to_map(surface)) == {:ok, surface}
    assert {:ok, json} = Surface.to_json(surface)
    assert Surface.from_json(json) == {:ok, surface}
    plain = surface([], "agg2")
    refute Map.has_key?(Surface.to_map(plain).surface, :variables)

    # Its faults, at [:variables, name | path], and a name held twice.
    assert {:error, faults} =
             Surface.new(
               name: "bad",
               state: %{"agg" => %{type: :text}},
               variables: %{
                 "agg" => %{type: :text},
                 "window" => %{type: :text},
                 "units" => %{type: :text},
                 "x" => %{type: :document},
                 "y" => %{type: :number, bindable: true},
                 "Bad" => %{type: :text}
               },
               cells: [{"macaw.table", source: "services"}]
             )

    assert {[:variables, "agg"], {:duplicate_state, "agg"}} in faults
    assert {[:variables, "window"], {:standard, "window"}} in faults
    assert {[:variables, "units"], {:standard, "units"}} in faults
    assert Enum.any?(faults, &match?({[:variables, "x", :type], {:enum, _}}, &1))
    assert {[:variables, "y", :bindable], :unknown_key} in faults
    assert {[:variables, "Bad"], {:type, :name}} in faults
  end

  @tag verifies: "preferences-held"
  test "each preference exists undeclared at :viewer scope, or :session with no viewer, and round-trips" do
    {:ok, validated} = Surface.validate(surface([], "theme"), @registry, @sources)
    {:ok, viewer} = State.new(validated, instances: %{viewer: "v-7", session: "visit-1"})
    {:ok, visit} = State.new(validated, instances: %{session: "visit-1"})

    assert State.preferences() == ["shortcuts", "theme", "units", "zone"]

    assert State.preferences(viewer) ==
             %{theme: nil, zone: "Etc/UTC", units: :as_posted, shortcuts: %{}}

    for name <- State.preferences() do
      assert State.identity(viewer, name) == {:ok, {:viewer, "v-7", name}}
      assert State.identity(visit, name) == {:ok, {:session, "visit-1", name}}
      assert Map.has_key?(State.values(viewer, :viewer), name)
      assert Map.has_key?(State.values(visit, :session), name)
      refute Map.has_key?(State.values(viewer, :surface), name)
    end

    chosen = %{
      "theme" => "dark",
      "zone" => "Europe/Paris",
      "units" => "us",
      "shortcuts" => %{"search" => "/", "help" => false}
    }

    for {name, value} <- chosen do
      assert {:ok, put, [^name], []} = State.put(viewer, %{name => value})

      # Persisted under the viewer's carrier and read back, the same value.
      carrier = State.persist(put, Url, %{})
      assert Map.has_key?(carrier["status"], name)
      assert {:ok, ^put, []} = State.restore(viewer, Url, carrier)

      # Personal, so never in a snapshot.
      refute Enum.any?(State.snapshot(put).states, &(&1.state == name))
    end

    {:ok, put, _changed, []} = State.put(viewer, chosen)

    assert State.preferences(put) == %{
             theme: "dark",
             zone: "Europe/Paris",
             units: :us,
             shortcuts: %{"search" => "/", "help" => false}
           }

    # A theme chooser sets it through a cell action, as any state.
    assert {:ok, themed, ["theme"]} =
             State.apply(viewer, event("status-services", "sort", %{"sort" => "light"}))

    assert State.preferences(themed).theme == "light"

    # Each judged by its kind.
    {:ok, _same, _changed, dropped} =
      State.put(viewer, %{
        "theme" => "Not a name",
        "zone" => "",
        "units" => "furlongs",
        "shortcuts" => %{"search" => 7}
      })

    assert {[:state, "theme"], {:type, :name}} in dropped
    assert {[:state, "zone"], {:type, :zone}} in dropped
    assert {[:state, "units"], {:enum, Macaw.Data.Quantity.systems()}} in dropped
    assert {[:state, "shortcuts"], {:type, :shortcuts}} in dropped

    # Declaring one is refused, as the other standard names are.
    assert {:error, [{[:state, "zone"], {:standard, "zone"}}]} =
             Surface.build("z",
               state: %{"zone" => %{type: :text}},
               cells: [{"macaw.table", source: "services"}]
             )
  end

  @tag verifies: "preferences-held"
  test "the preferences reach every cell's context, and a change renders every cell again" do
    surface =
      Surface.build!("two",
        cells: [{"macaw.table", name: "a", source: "services"}, {"test.brush", name: "b"}]
      )

    {:ok, validated} = Surface.validate(surface, @registry, @sources)
    {:ok, state} = State.new(validated, instances: %{viewer: "v-7"})
    {:ok, state, _changed, []} = State.put(state, %{"zone" => "Asia/Tokyo", "units" => :metric})

    env = [now: @now, ceiling: 100, sources: @sources, state: state]
    fetched = Surface.fetch(validated, env)
    {:ok, cells} = Surface.cells(validated, fetched, env)

    for cell <- cells do
      assert cell.assigns.context.preferences == %{
               zone: "Asia/Tokyo",
               units: :metric,
               shortcuts: %{},
               locale: Macaw.Data.Format.Locale.english()
             }
    end

    for name <- State.preferences() do
      assert State.affected(state, [name]) == %{fetch: [], render: ["a", "b"]}
    end
  end

  @tag verifies: "window-reset-event"
  test "a reset from a component writing window is its own event, back to the window's initial value" do
    surface =
      Surface.build!("map",
        cells: [{"test.brush", name: "brush"}, {"macaw.table", source: "services"}]
      )

    {:ok, validated} = Surface.validate(surface, @registry, @sources)
    {:ok, state} = State.new(validated)

    {:ok, brushed, ["window"]} =
      State.apply(state, event("map-brush", "brush", %{from: 1, to: 2}))

    assert State.get(brushed, "window") == {:ok, %{from: 1, to: 2}}

    # Whatever it carries, a reset takes the window back to its initial value.
    for value <- [nil, %{from: 5, to: 9}, "anything"] do
      assert {:ok, reset, ["window"]} = State.apply(brushed, event("map-brush", "reset", value))
      assert State.get(reset, "window") == {:ok, nil}
    end

    # A reset of a window at its initial value changes nothing.
    assert {:ok, ^state, []} = State.apply(state, event("map-brush", "reset", nil))

    # From the wire too.
    payload = ~s({"instance":"map-brush","name":"reset","value":null})
    assert {:ok, wired} = State.event(validated, %{"mw" => payload}, @now)
    assert {:ok, _reset, ["window"]} = State.apply(brushed, wired)
  end

  @tag verifies: "param-initial-scopes"
  test "initial {:param, name} resolves in each of the six held scopes, and :local is never asked" do
    for scope <- State.held_scopes() do
      surface =
        Surface.build!("status",
          state: %{"pick" => %{type: :category, initial: {:param, "service"}, scope: scope}},
          cells: [{"macaw.table", source: "services"}]
        )

      {:ok, validated} = Surface.validate(surface, @registry, @sources)
      instances = %{page: "/p", region: "main", session: "visit", viewer: "viewer"}

      assert {:ok, state} =
               State.new(validated, params: %{"service" => "api"}, instances: instances)

      assert State.get(state, "pick") == {:ok, "api"}
      assert {:ok, {^scope, _instance, "pick"}} = State.identity(state, "pick")

      assert State.new(validated) ==
               {:error, [{[:state, "pick", :initial], {:missing_param, "service"}}]}
    end

    local =
      Surface.build!("status",
        state: %{"pick" => %{type: :category, initial: {:param, "service"}, scope: :local}},
        cells: [{"macaw.table", source: "services"}]
      )

    {:ok, validated} = Surface.validate(local, @registry, @sources)
    assert {:ok, state} = State.new(validated)
    assert State.get(state, "pick") == :error
  end
end
