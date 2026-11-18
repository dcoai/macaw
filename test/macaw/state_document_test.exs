defmodule Macaw.StateDocumentTest do
  # State on a surface, as the document holds it and validation judges it (spec/03 §1.1,
  # §1.3, §1.4; spec/06 §3.1, §3.2, §3.4).
  use ExUnit.Case, async: true

  alias Macaw.{Registry, State, Surface}
  alias Macaw.Layers.Fragment
  alias Macaw.State.Source
  alias Macaw.Test.Rows

  doctest Macaw.State
  doctest Macaw.State.Source

  @registry Registry.new!([Macaw.Builtin])
  @params %{"agg" => %{type: :category, values: ["max", "mean"], default: "mean"}}
  @table %{component: "macaw.table", source: "services"}

  defp sources, do: %{"services" => {%Rows{params: @params}, nil}}

  # A stacked surface, its cells in name order.
  defp surface(attrs) do
    cells = Keyword.get(attrs, :cells, %{"t" => @table})
    order = if is_map(cells), do: cells |> Map.keys() |> Enum.sort(), else: []

    Surface.new(
      Keyword.merge([name: "status", layout: {:stack, order: order}, cells: cells], attrs)
    )
  end

  defp validate(attrs) do
    {:ok, s} = surface(attrs)
    Surface.validate(s, @registry, sources())
  end

  @tag verifies: "state-entries"
  test "a surface's state builds with its defaults; every bad entry is a fault at once by path" do
    assert {:ok, s} =
             surface(
               state: %{
                 "sort" => %{type: :text, initial: :latency},
                 :order => %{type: :category, values: [:asc, :desc], initial: "asc"},
                 "region" => %{type: :category, initial: {:host, :region}},
                 "count" => [type: :number]
               }
             )

    assert s.state == %{
             "sort" => %Source{type: :text, initial: "latency"},
             "order" => %Source{type: :category, values: ["asc", "desc"], initial: "asc"},
             "region" => %Source{type: :category, initial: {:host, "region"}},
             "count" => %Source{type: :number, values: nil, initial: nil, scope: :surface}
           }

    # Both persistences default to keeping a source: persistence and snapshots.
    assert %Source{persist: true, snapshot: true} = s.state["count"]

    assert {:error, faults} =
             surface(
               state: %{
                 "Bad Name" => %{type: :text},
                 "entry" => :text,
                 "key" => %{type: :text, ttl: 5},
                 "untyped" => %{},
                 "money" => %{type: :money},
                 "empty" => %{type: :number, values: []},
                 "twice" => %{type: :category, values: ["a", "a"]},
                 "mixed" => %{type: :number, values: [1, "two"]},
                 "typed" => %{type: :number, initial: "x"},
                 "outside" => %{type: :category, values: ["a"], initial: "b"},
                 "host" => %{type: :text, initial: {:host, 3}},
                 "scoped" => %{type: :text, scope: :global},
                 "flags" => %{type: :text, persist: "no", snapshot: 0},
                 "selection" => %{type: :identity},
                 "window" => %{type: :window}
               }
             )

    assert faults == [
             {[:state, "Bad Name"], {:type, :name}},
             {[:state, "empty", :values], {:type, {:list, :number}}},
             {[:state, "entry"], {:type, :map}},
             {[:state, "flags", :persist], {:type, :boolean}},
             {[:state, "flags", :snapshot], {:type, :boolean}},
             {[:state, "host", :initial], {:type, :name}},
             {[:state, "key", :ttl], :unknown_key},
             {[:state, "mixed", :values], {:type, {:list, :number}}},
             {[:state, "money", :type], {:enum, Source.types()}},
             {[:state, "outside", :initial], {:not_allowed, "b"}},
             {[:state, "scoped", :scope], {:enum, State.scopes()}},
             {[:state, "selection"], {:standard, "selection"}},
             {[:state, "twice", :values], {:duplicate, "a"}},
             {[:state, "typed", :initial], {:type, :number}},
             {[:state, "untyped", :type], :required},
             {[:state, "window"], {:standard, "window"}}
           ]

    assert surface(state: [1]) == {:error, [{[:state], {:type, :map}}]}

    # No atom is made from a state's name or a literal.
    name = "never_an_atom_#{System.unique_integer([:positive])}"

    assert {:ok, _} =
             surface(state: %{name => %{type: :category, values: [name], initial: name}})

    assert_raise ArgumentError, fn -> String.to_existing_atom(name) end
  end

  @tag verifies: "state-forms"
  test "state round-trips through the map and JSON forms; no state writes no state key" do
    {:ok, plain} = surface([])
    {:ok, plain_json} = Surface.to_json(plain)
    refute Map.has_key?(Surface.to_map(plain).surface, :state)
    refute plain_json =~ "state"

    {:ok, s} =
      surface(
        state: %{
          "sort" => %{type: :text, initial: "latency"},
          "order" => %{type: :category, values: ["asc", "desc"], initial: "asc"},
          "region" => %{type: :category, initial: {:host, "region"}},
          "at" => %{type: :time, initial: ~U[2026-11-10 12:00:00Z]},
          "pin" => %{type: :point, initial: {13.4, 52.5}}
        }
      )

    # The entries are written with their defaults left out.
    assert Surface.to_map(s).surface.state["sort"] == %{type: :text, initial: "latency"}

    assert Surface.to_map(s).surface.state["region"] == %{
             type: :category,
             initial: {:host, "region"}
           }

    assert Surface.from_map(Surface.to_map(s)) == {:ok, s}

    {:ok, json} = Surface.to_json(s)
    assert json =~ ~s("initial":{"$host":"region"})
    assert json =~ ~s("type":{"$atom":"category"})
    assert Surface.from_json(json) == {:ok, s}

    # A layer adds and replaces state sources by name.
    lower = Surface.to_map(s) |> Map.delete(:version)

    higher = %{
      surface: %{
        state: %{
          "sort" => %{type: :text, initial: "p99"},
          "extra" => %{type: :number}
        }
      }
    }

    assert {:ok, stacked} =
             Surface.from_map(Map.put(Fragment.stack(Surface, [lower, higher]), :version, 1))

    assert stacked.state["sort"] == %Source{type: :text, initial: "p99"}
    assert stacked.state["extra"] == %Source{type: :number}
    assert stacked.state["order"] == s.state["order"]
  end

  @tag verifies: "state-cell-actions"
  test "a cell's actions build, round-trip and validate; every bad action is a fault at once" do
    # The five paths are macaw_component's list, the one its default actions take.
    assert State.event_paths() == Macaw.Component.Declarations.event_paths()

    assert State.event_paths() == [
             {:event, :value},
             {:event, [:value, "key"]},
             {:event, :identity},
             {:event, [:identity, "field"]},
             {:event, [:row, "field"]}
           ]

    actions = [
      %{on: "sort", set: "sort", value: {:event, [:value, "sort"]}},
      %{on: :sort, set: :order, value: {:event, [:value, :order]}},
      %{on: "select", set: "selection", value: {:event, :identity}},
      %{on: "select", set: "host", value: {:event, [:identity, "host"]}},
      %{on: "select", set: "region", value: {:event, [:row, "region"]}},
      %{on: "select", set: "sort", value: {:event, :value}}
    ]

    state = %{
      "sort" => %{type: :text},
      "order" => %{type: :category, values: ["asc", "desc"]},
      "host" => %{type: :category},
      "region" => %{type: :category}
    }

    {:ok, s} = surface(state: state, cells: %{"t" => Map.put(@table, :actions, actions)})

    assert Enum.at(s.cells["t"].actions, 1) == %{
             on: "sort",
             set: "order",
             value: {:event, [:value, "order"]}
           }

    assert Surface.from_map(Surface.to_map(s)) == {:ok, s}
    {:ok, json} = Surface.to_json(s)
    assert json =~ ~s({"$event":["value","sort"]})
    assert json =~ ~s({"$event":"identity"})
    assert Surface.from_json(json) == {:ok, s}

    assert {:ok, validated} = Surface.validate(s, @registry, sources())
    # Its own actions on sort and select; the table's default on range still applies.
    assert validated.cells["t"].actions ==
             s.cells["t"].actions ++
               [%{on: "range", set: "t.first", value: {:event, [:value, "first"]}}]

    # The shape, judged as the cell is built.
    assert {:error, faults} =
             surface(
               cells: %{
                 "t" =>
                   Map.put(@table, :actions, [
                     :sort,
                     %{set: "sort", value: {:event, :value}, then: 1},
                     %{on: "sort", set: 7, value: {:event, :row}},
                     %{on: "sort", set: "sort"},
                     %{on: "sort", set: "sort", value: {:event, [:value, 7]}}
                   ]),
                 "u" => Map.put(@table, :actions, %{})
               }
             )

    assert faults == [
             {[:cells, "t", :actions, 0], {:type, :action}},
             {[:cells, "t", :actions, 1, :on], :required},
             {[:cells, "t", :actions, 1, :then], :unknown_key},
             {[:cells, "t", :actions, 2, :set], {:type, :name}},
             {[:cells, "t", :actions, 2, :value], {:type, :event_path}},
             {[:cells, "t", :actions, 3, :value], :required},
             {[:cells, "t", :actions, 4, :value], {:type, :event_path}},
             {[:cells, "u", :actions], {:type, :list}}
           ]

    # The event and the state, judged at validation.
    assert validate(
             state: %{"sort" => %{type: :text}},
             cells: %{
               "t" =>
                 Map.put(@table, :actions, [
                   %{on: "drag", set: "sort", value: {:event, :value}},
                   %{on: "sort", set: "nope", value: {:event, :value}}
                 ])
             }
           ) ==
             {:error,
              [
                {[:cells, "t", :actions, 0, :on], {:undeclared, "drag"}},
                {[:cells, "t", :actions, 1, :set], {:unknown_state, "nope"}}
              ]}

    # A cell whose component or settings fail has its actions unchecked.
    unchecked = fn cell ->
      validate(state: %{"sort" => %{type: :text}}, cells: %{"t" => cell})
    end

    action = [%{on: "sort", set: "sort", value: {:event, :value}}]

    assert {:error, faults} =
             unchecked.(%{component: "nope", actions: action, source: "services"})

    assert {[:cells, "t", :actions], {:unchecked, :component}} in faults

    assert {:error, faults} =
             unchecked.(Map.merge(@table, %{settings: %{"caption" => 7}, actions: action}))

    assert {[:cells, "t", :actions], {:unchecked, :settings}} in faults
  end

  @tag verifies: "state-bound"
  test "settings, request params and slots bound to state validate; every bad binding is a fault" do
    state = %{
      "sort" => %{type: :text, initial: "v"},
      "order" => %{type: :category, values: ["asc", "desc"], initial: "desc"},
      "agg" => %{type: :category, values: ["max", "mean"], initial: "max"},
      "label" => %{type: :text, initial: "hello"}
    }

    cells = %{
      "t" =>
        Map.merge(@table, %{
          settings: %{"sort" => {:state, :sort}, "order" => {:state, "order"}},
          params: %{"agg" => {:state, "agg"}}
        }),
      "label" => %{
        component: "macaw.table",
        source: {:state, "label"},
        fields: %{"columns" => ["label"]}
      }
    }

    assert {:ok, s} = surface(state: state, cells: cells)
    assert s.cells["t"].settings["sort"] == {:state, "sort"}
    assert Surface.from_map(Surface.to_map(s)) == {:ok, s}
    {:ok, json} = Surface.to_json(s)
    assert json =~ ~s({"$state":"agg"})
    assert Surface.from_json(json) == {:ok, s}

    assert {:ok, v} = Surface.validate(s, @registry, sources())
    t = v.cells["t"]
    assert t.bound == %{"sort" => "sort", "order" => "order", "first" => "t.first"}
    # Declarations and settings see each bound parameter at its default.
    assert t.settings["sort"] == "" and t.settings["order"] == "asc"
    # A bound request param is judged at the state's initial value.
    assert t.slots["rows"].bound == %{"agg" => "agg"}
    assert t.slots["rows"].params == %{"agg" => "max"}
    # A slot bound to a state reads one field named as the state, of its type.
    assert v.cells["label"].slots["rows"].source == {:state, "label"}
    assert v.cells["label"].slots["rows"].fields == %{"columns" => ["label"]}

    bad_state =
      Map.merge(state, %{
        "count" => %{type: :number, initial: 3},
        "free" => %{type: :category},
        "wide" => %{type: :category, values: ["asc", "desc", "up"]},
        "agg_bad" => %{type: :category, values: ["max", "sum"], initial: "sum"}
      })

    bad = %{
      "t" =>
        Map.merge(@table, %{
          settings: %{
            "sort" => {:state, "nope"},
            "caption" => {:state, "label"},
            "order" => {:state, "count"}
          },
          params: %{"agg" => {:state, "missing"}}
        }),
      "u" =>
        Map.merge(@table, %{
          settings: %{"order" => {:state, "free"}, "sort" => {:state, "selection"}},
          params: %{"agg" => {:state, "agg_bad"}}
        }),
      "w" => Map.merge(@table, %{settings: %{"order" => {:state, "wide"}}}),
      "s1" => %{component: "macaw.table", source: {:state, "nope"}},
      "s2" => %{component: "macaw.table", source: {:state, "window"}},
      "s3" => %{
        component: "macaw.table",
        source: {:state, "label"},
        fields: %{"columns" => ["other"]}
      }
    }

    assert {:error, faults} = validate(state: bad_state, cells: bad)

    assert faults == [
             {[:cells, "s1", :source], {:unknown_state, "nope"}},
             {[:cells, "s2", :source], {:standard, "window"}},
             {[:cells, "s3", :fields, "columns"], {:missing, "other"}},
             {[:cells, "t", :params, "agg"], {:unknown_state, "missing"}},
             {[:cells, "t", :settings, "caption"], {:not_bindable, "caption"}},
             {[:cells, "t", :settings, "order"], {:state_type, "count", :number, :category}},
             {[:cells, "t", :settings, "sort"], {:unknown_state, "nope"}},
             {[:cells, "u", :params, "agg"], {:enum, ["max", "mean"]}},
             {[:cells, "u", :settings, "order"], {:state_values, "free"}},
             {[:cells, "u", :settings, "sort"], {:state_type, "selection", :identity, :text}},
             {[:cells, "w", :settings, "order"], {:state_values, "wide"}}
           ]

    assert {:error, [{[:cells, "t", :settings, "sort"], {:type, :name}}]} =
             surface(cells: %{"t" => Map.put(@table, :settings, %{"sort" => {:state, 7}})})
  end
end
