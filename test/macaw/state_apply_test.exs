defmodule Macaw.StateApplyTest do
  # Applying events to a surface's state (spec/03 §1.2, §1.3, §1.5, §1.6, §2).
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Macaw.{Registry, State, Surface}
  alias Macaw.Data.{Event, Schema}
  alias Macaw.State.Source
  alias Macaw.Test.Rows

  @now ~U[2026-11-10 12:00:00Z]
  @registry Registry.new!([Macaw.Builtin, Macaw.Test.SurfacePackage, Macaw.Test.StatePackage])
  @params %{"agg" => %{type: :category, values: ["max", "mean"], default: "mean"}}

  defp sources do
    plain = Schema.new!(%{"v" => %{type: :number}, "host" => %{type: :category, identity: true}})

    %{
      "services" => {%Rows{params: @params, name: "services"}, nil},
      "plain" => {%Rows{schema: plain, name: "plain"}, nil}
    }
  end

  defp state(attrs) do
    cells = Keyword.fetch!(attrs, :cells)
    order = cells |> Map.keys() |> Enum.sort()

    {:ok, surface} =
      Surface.new(Keyword.merge([name: "status", layout: {:stack, order: order}], attrs))

    {:ok, validated} = Surface.validate(surface, @registry, sources())
    {:ok, state} = State.new(validated)
    {validated, state}
  end

  defp event(instance, name, fields \\ []) do
    {:ok, event} =
      Event.new([name: name, instance: instance, initiator: :visitor, time: @now] ++ fields)

    event
  end

  @table %{component: "macaw.table", source: "services"}

  @sorting %{
    "sort" => %{type: :text, initial: "v"},
    "order" => %{type: :category, values: ["asc", "desc"], initial: "asc"},
    "agg" => %{type: :category, values: ["max", "mean", "sum"], initial: "max"},
    "host" => %{type: :category}
  }

  @tag verifies: "state-standard-writes"
  test "selection and window exist undeclared, written only by events of components declaring them" do
    {_v, s} =
      state(
        cells: %{
          "a" => Map.put(@table, :settings, %{"identity" => "host"}),
          "b" => Map.put(@table, :settings, %{"identity" => "host"}),
          "w" => %{component: "test.brush"}
        }
      )

    assert {State.get(s, "selection"), State.get(s, "window")} == {{:ok, nil}, {:ok, nil}}

    # An identity writes selection, from a component that writes it; two tables share it.
    assert {:ok, s1, ["selection"]} =
             State.apply(s, event("status-a", "select", identity: %{"host" => "a"}))

    assert State.get(s1, "selection") == {:ok, %{"host" => "a"}}

    assert {:ok, s2, ["selection"]} =
             State.apply(s1, event("status-b", "select", identity: %{"host" => "b"}))

    assert State.get(s2, "selection") == {:ok, %{"host" => "b"}}

    # An event with no identity and a window value writes window; nil clears it.
    window = %{last: 300}
    assert {:ok, w1, ["window"]} = State.apply(s, event("status-w", "brush", value: window))
    assert State.get(w1, "window") == {:ok, window}

    span = %{from: ~U[2026-11-10 10:00:00Z], to: @now, as_of: ~U[2026-11-10 11:00:00Z]}
    assert {:ok, w2, ["window"]} = State.apply(w1, event("status-w", "brush", value: span))
    assert State.get(w2, "window") == {:ok, span}
    assert {:ok, w3, ["window"]} = State.apply(w2, event("status-w", "brush"))
    assert w3 == s

    # A component that doesn't write window or selection writes neither.
    # (The table's sort event still runs its default actions, on its own per-cell state.)
    assert {:ok, sorted, changed} = State.apply(s, event("status-a", "sort", value: %{last: 60}))
    refute "window" in changed
    assert State.get(sorted, "window") == {:ok, nil}
    assert State.apply(s, event("status-w", "brush", identity: %{"host" => "a"})) == {:ok, s, []}

    # A value of the wrong type is refused, and the state is unchanged.
    for bad <- [
          %{last: -1},
          %{"last" => 60},
          %{from: @now},
          %{from: @now, to: ~U[2026-11-10 10:00:00Z]}
        ] do
      assert State.apply(w1, event("status-w", "brush", value: bad)) ==
               {:error, [{[:state, "window"], {:type, :window}}]}
    end
  end

  @tag verifies: "state-scope-identity"
  test "state is identified by its scope, the surface and its name, never by the cell" do
    {_v, s} =
      state(
        cells: %{
          "a" => Map.put(@table, :settings, %{"identity" => "host"}),
          "b" => Map.put(@table, :settings, %{"identity" => "host"})
        }
      )

    {:ok, s, _} = State.apply(s, event("status-a", "select", identity: %{"host" => "a"}))
    {:ok, s, _} = State.apply(s, event("status-b", "select", identity: %{"host" => "b"}))

    # One value, by the surface's name and the state's name: no cell's copy.
    assert s.surface == "status"
    # Each cell's sort is its own, by its name (spec/03 §1.3); the selection is the surface's.
    assert Map.keys(State.values(s)) -- State.preferences() ==
             [
               "a.first",
               "a.order",
               "a.sort",
               "b.first",
               "b.order",
               "b.sort",
               "selection",
               "window"
             ]

    assert State.get(s, "selection") == {:ok, %{"host" => "b"}}
    assert State.identity(s, "selection") == {:ok, {:surface, "status", "selection"}}
    assert State.identity(s, "a.sort") == {:ok, {:surface, "status", "a.sort"}}

    # A state source's scope defaults to :surface; one outside the seven is refused.
    assert {:ok, %Source{scope: :surface}} = Source.new(%{type: :text})

    assert Source.new(%{type: :text, scope: :global}) ==
             {:error, [{[:scope], {:enum, State.scopes()}}]}
  end

  @tag verifies: "state-apply"
  test "apply/2 runs the standard writes, then the cell's set actions in order, all or nothing" do
    actions = [
      %{on: "sort", set: "sort", value: {:event, [:value, "sort"]}},
      %{on: "sort", set: "order", value: {:event, [:value, "order"]}},
      %{on: "select", set: "host", value: {:event, [:identity, "host"]}},
      %{on: "select", set: "agg", value: {:event, [:row, "agg"]}},
      %{on: "select", set: "agg", value: {:event, [:row, :later]}}
    ]

    cell =
      Map.merge(@table, %{
        settings: %{
          "identity" => "host",
          "sort" => {:state, "sort"},
          "order" => {:state, "order"}
        },
        params: %{"agg" => {:state, "agg"}},
        actions: actions
      })

    {_v, s} = state(state: @sorting, cells: %{"t" => cell})

    # Several actions on one event, in order; the changed names in name order.
    sort = event("status-t", "sort", value: %{"sort" => "host", "order" => "desc"})
    assert {:ok, sorted, ["order", "sort"]} = State.apply(s, sort)

    assert {State.get(sorted, "sort"), State.get(sorted, "order")} ==
             {{:ok, "host"}, {:ok, "desc"}}

    # The standard write first, then the actions; the later of two on one state wins. Only
    # the named fields are read: the row is never held.
    row = %{"agg" => "sum", :later => "mean", "secret" => "never-held"}
    pick = event("status-t", "select", identity: %{"host" => "b"}, row: row)
    assert {:ok, picked, ["agg", "host", "selection"]} = State.apply(s, pick)
    assert State.get(picked, "agg") == {:ok, "mean"}
    assert State.get(picked, "selection") == {:ok, %{"host" => "b"}}
    refute inspect(picked) =~ "never-held"

    # Equal states and events give equal results; nothing reads a clock, and an event's
    # time is its own.
    assert State.apply(s, pick) == State.apply(s, %{pick | time: ~U[2001-01-01 00:00:00Z]})

    # An event that changes nothing.
    assert State.apply(sorted, sort) == {:ok, sorted, []}

    # Faults, the state unchanged: an unknown instance, an undeclared event, a value of the
    # wrong type or outside the values, and a bound param the source refuses.
    assert State.apply(s, event("status-x", "sort")) ==
             {:error, [{[:instance], {:unknown_instance, "status-x"}}]}

    assert State.apply(s, event("status-t", "drag")) ==
             {:error, [{[:name], {:undeclared, "drag"}}]}

    assert State.apply(s, event("status-t", "sort", value: %{"sort" => 7, "order" => "up"})) ==
             {:error,
              [{[:state, "order"], {:not_allowed, "up"}}, {[:state, "sort"], {:type, :text}}]}

    refused =
      event("status-t", "select",
        identity: %{"host" => "b"},
        row: %{"agg" => "sum", later: "sum"}
      )

    assert State.apply(s, refused) ==
             {:error, [{[:cells, "t", :params, "agg"], {:enum, ["max", "mean"]}}]}
  end

  @tag verifies: "state-affected"
  test "affected/2 lists the slots to fetch and the cells to render, in reading order" do
    state = Map.merge(@sorting, %{"pick" => %{type: :number}, "level" => %{type: :number}})

    {v, s} =
      state(
        state: state,
        cells: %{
          "a" => Map.put(@table, :settings, %{"sort" => {:state, "sort"}}),
          "b" => Map.put(@table, :params, %{"agg" => {:state, "agg"}}),
          "c" => %{component: "test.counter", slots: %{"rows" => %{source: {:state, "pick"}}}},
          "d" => %{component: "macaw.table", source: "plain"},
          "e" => %{component: "test.dial", settings: %{"level" => {:state, "level"}}}
        }
      )

    # A bound setting renders its cell again, and fetches its slots again: the order and
    # budget its component asks for read the settings, so the sort reaches the request.
    assert State.affected(s, ["sort"]) == %{fetch: [{"a", "rows"}], render: ["a"]}
    assert State.affected(s, ["level"]) == %{fetch: [], render: ["e"]}

    sources = Map.put(sources(), "services", {%Rows{params: @params, requests: self()}, nil})
    sorted = %{s | values: %{s.values | "sort" => "host"}}
    fetched = Surface.fetch(v, sources: sources, now: @now, ceiling: 1_000, state: sorted)
    assert fetched["a"].drawn == :no_data
    assert_received {:request, "rows", %{order: [{"host", :asc}]}}
    assert State.affected(s, ["agg"]) == %{fetch: [{"b", "rows"}], render: ["b"]}
    assert State.affected(s, ["pick"]) == %{fetch: [{"c", "rows"}], render: ["c"]}

    # window reaches only the slots whose source has a :time window field.
    assert State.affected(s, ["window"]) ==
             %{fetch: [{"a", "rows"}, {"b", "rows"}], render: ["a", "b"]}

    assert State.affected(s, ["window", "sort", "pick"]) ==
             %{fetch: [{"a", "rows"}, {"b", "rows"}, {"c", "rows"}], render: ["a", "b", "c"]}

    assert State.affected(s, ["nope"]) == %{fetch: [], render: []}
    assert State.affected(s, []) == %{fetch: [], render: []}
  end

  @tag verifies: "state-window-time"
  test "a window written by an event reaches the requests of slots with a :time window field" do
    {v, s} =
      state(
        cells: %{
          "w" => %{component: "test.brush"},
          "t" => %{component: "macaw.table", source: "services"}
        }
      )

    {:ok, s, ["window"]} = State.apply(s, event("status-w", "brush", value: %{last: 60}))

    sources = %{"services" => {%Rows{params: @params, requests: self(), name: "services"}, nil}}
    Surface.fetch(v, sources: sources, now: @now, ceiling: 1_000, state: s)
    assert_received {:request, "services", %{window: [~U[2026-11-10 11:59:00.000Z], @now]}}
  end

  @tag verifies: "state-event"
  test "event/3 reads a payload into a visitor event, or every fault at once" do
    actions = [
      %{on: "sort", set: "sort", value: {:event, [:value, "sort"]}},
      %{on: "sort", set: "at", value: {:event, [:value, "at"]}},
      %{on: "select", set: "at", value: {:event, :value}}
    ]

    cell = Map.merge(@table, %{settings: %{"identity" => "host"}, actions: actions})

    {v, _s} =
      state(state: %{"sort" => %{type: :text}, "at" => %{type: :time}}, cells: %{"t" => cell})

    mw = fn payload -> %{"mw" => JSON.encode!(payload)} end

    sort =
      mw.(%{
        "instance" => "status-t",
        "name" => "sort",
        "value" => %{"sort" => "v", "at" => "2026-11-10T13:00:00+01:00"}
      })

    assert {:ok, %Event{} = e} = State.event(v, Map.put(sort, "value", "v"), @now)

    assert {e.name, e.instance, e.initiator, e.time, e.identity} ==
             {"sort", "status-t", :visitor, @now, nil}

    # A time an action sets is read from ISO 8601.
    assert e.value == %{"sort" => "v", "at" => ~U[2026-11-10 12:00:00Z]}

    select =
      mw.(%{
        "instance" => "status-t",
        "name" => "select",
        "identity" => %{"host" => "b"},
        "value" => "noon"
      })

    assert State.event(v, select, @now) == {:error, [{[:value], {:type, :time}}]}

    assert State.event(v, %{"value" => "x"}, @now) == {:error, [{[], {:type, :event_params}}]}
    assert State.event(v, "mw", @now) == {:error, [{[], {:type, :event_params}}]}

    big = %{"mw" => String.duplicate("a", 8193)}
    assert State.event(v, big, @now) == {:error, [{[:mw], {:limit, :bytes, 8192, 8193}}]}
    assert State.event(v, %{"mw" => "{nope"}, @now) == {:error, [{[:mw], :json}]}
    assert State.event(v, %{"mw" => 7}, @now) == {:error, [{[:mw], :json}]}
    assert State.event(v, mw.([1]), @now) == {:error, [{[:mw], {:type, :map}}]}

    assert State.event(v, mw.(%{"extra" => 1, "identity" => [1]}), @now) ==
             {:error,
              [
                {[:identity], {:type, :identity}},
                {[:instance], :required},
                {[:name], :required},
                {["extra"], :unknown_key}
              ]}

    assert State.event(v, mw.(%{"instance" => "status-x", "name" => "sort"}), @now) ==
             {:error, [{[:instance], {:unknown_instance, "status-x"}}]}

    assert State.event(
             v,
             mw.(%{"instance" => "status-t", "name" => "drag", "identity" => %{"host" => %{}}}),
             @now
           ) ==
             {:error, [{[:identity], {:type, :identity}}, {[:name], {:undeclared, "drag"}}]}
  end

  @tag verifies: "state-wire-terms"
  test "event/3 reads every value into its term at the edge, by where it goes" do
    actions = [
      %{on: "sort", set: "spot", value: {:event, [:value, "spot"]}},
      %{on: "sort", set: "tint", value: {:event, [:value, "tint"]}},
      %{on: "sort", set: "label", value: {:event, [:value, "label"]}},
      %{on: "select", set: "seen", value: {:event, [:identity, "seen"]}}
    ]

    {v, s} =
      state(
        state: %{
          "spot" => %{type: :point},
          "tint" => %{type: :color},
          "label" => %{type: :text},
          "seen" => %{type: :time}
        },
        cells: %{
          "w" => %{component: "test.brush"},
          "t" => Map.merge(@table, %{settings: %{"identity" => "t"}, actions: actions})
        }
      )

    mw = fn payload -> %{"mw" => JSON.encode!(payload)} end
    brush = &mw.(%{"instance" => "status-w", "name" => "brush", "value" => &1})

    # A window: its keys read through a fixed table, its times as UTC DateTimes; the event
    # holds what Elixir would have built, which apply/2 writes.
    from = "2026-11-10T11:00:00+01:00"
    to = "2026-11-10T11:30:00Z"
    assert {:ok, e} = State.event(v, brush.(%{"from" => from, "to" => to, "as_of" => to}), @now)
    window = %{from: ~U[2026-11-10 10:00:00Z], to: ~U[2026-11-10 11:30:00Z], as_of: e.value.to}
    assert e.value == window
    assert {:ok, s1, ["window"]} = State.apply(s, e)
    assert State.get(s1, "window") == {:ok, window}

    assert {:ok, %{value: %{last: 3600}} = last} = State.event(v, brush.(%{"last" => 3600}), @now)
    assert {:ok, _s, ["window"]} = State.apply(s, last)

    assert {:ok, %{value: nil} = clear} = State.event(v, brush.(nil), @now)
    assert {:ok, ^s1, []} = State.apply(s1, %{clear | value: window})
    assert {:ok, _s, ["window"]} = State.apply(s1, clear)

    # A key that is none of the four, and a time that isn't one, at their paths at once.
    assert State.event(v, brush.(%{"from" => "noon", "upto" => to, "to" => to}), @now) ==
             {:error, [{[:value, "from"], {:type, :time}}, {[:value, "upto"], :unknown_key}]}

    # Whether the keys make a window is apply/2's to judge.
    {:ok, odd} = State.event(v, brush.(%{"last" => -5}), @now)
    assert State.apply(s, odd) == {:error, [{[:state, "window"], {:type, :window}}]}

    # An identity's field is read by its schema's type: a :time field is a DateTime, so the
    # selection equals the row's identity. A field no schema has is read by the type of the
    # state an action sets from it.
    select = fn identity ->
      mw.(%{"instance" => "status-t", "name" => "select", "identity" => identity})
    end

    assert {:ok, e} =
             State.event(v, select.(%{"t" => "2026-11-10T12:00:00Z", "seen" => to}), @now)

    assert e.identity == %{"t" => @now, "seen" => ~U[2026-11-10 11:30:00Z]}
    assert {:ok, s2, ["seen", "selection"]} = State.apply(s, e)
    assert State.get(s2, "selection") == {:ok, %{"t" => @now, "seen" => ~U[2026-11-10 11:30:00Z]}}

    assert State.event(v, select.(%{"t" => 12, "seen" => "later"}), @now) ==
             {:error, [{[:identity, "seen"], {:type, :time}}, {[:identity, "t"], {:type, :time}}]}

    # A value an action sets is read by its state's type: a point from [lon, lat], a color
    # from CSS text; a type JSON holds as it is (text) arrives as it was.
    sort = &mw.(%{"instance" => "status-t", "name" => "sort", "value" => &1})

    assert {:ok, e} =
             State.event(
               v,
               sort.(%{"spot" => [-73.5, 45.5], "tint" => "#ff0000", "label" => "x"}),
               @now
             )

    assert e.value == %{
             "spot" => {-73.5, 45.5},
             "tint" => Macaw.Layers.Color.parse("#ff0000"),
             "label" => "x"
           }

    assert {:ok, s3, ["label", "spot", "tint"]} = State.apply(s, e)
    assert State.get(s3, "spot") == {:ok, {-73.5, 45.5}}

    assert State.event(v, sort.(%{"spot" => [1], "tint" => "not a color"}), @now) ==
             {:error, [{[:value, "spot"], {:type, :point}}, {[:value, "tint"], {:type, :color}}]}

    # One place set into states of two such types is read by the first in type order, and
    # apply/2 refuses the other.
    both = [
      %{on: "sort", set: "at", value: {:event, :value}},
      %{on: "sort", set: "spot", value: {:event, :value}}
    ]

    {vb, sb} =
      state(
        state: %{"at" => %{type: :time}, "spot" => %{type: :point}},
        cells: %{"t" => Map.put(@table, :actions, both)}
      )

    assert {:ok, %{value: ~U[2026-11-10 11:30:00Z]} = e} =
             State.event(
               vb,
               mw.(%{"instance" => "status-t", "name" => "sort", "value" => to}),
               @now
             )

    assert State.apply(sb, e) == {:error, [{[:state, "spot"], {:type, :point}}]}

    # Null is nil for every type.
    assert {:ok, e} = State.event(v, sort.(%{"spot" => nil, "tint" => nil}), @now)
    assert e.value == %{"spot" => nil, "tint" => nil}
  end

  @tag verifies: "state-event"
  property "event/3 answers a value over generated payloads, never a raise" do
    {v, _s} = state(cells: %{"t" => @table})

    json =
      tree(
        one_of([
          constant(nil),
          boolean(),
          integer(),
          string(:printable, max_length: 8),
          member_of(["status-t", "sort", "select", "2026-11-10T12:00:00Z"])
        ]),
        fn child ->
          one_of([
            list_of(child, max_length: 3),
            map(
              list_of(tuple({member_of(~w(instance name value identity host x)), child}),
                max_length: 4
              ),
              &Map.new/1
            )
          ])
        end
      )

    check all(
            payload <- json,
            text <- one_of([constant(nil), string(:printable, max_length: 20)])
          ) do
      for params <- [%{"mw" => JSON.encode!(payload)}, %{"mw" => text}, payload] do
        assert match?({:ok, %Event{}}, State.event(v, params, @now)) or
                 match?({:error, [_ | _]}, State.event(v, params, @now))
      end
    end
  end

  @tag verifies: "state-wire-terms"
  property "a term Client.event/3 writes, event/3 reads back as the same term" do
    actions =
      for name <- ~w(at spot tint n label),
          do: %{on: "sort", set: name, value: {:event, [:value, name]}}

    {v, _s} =
      state(
        state: %{
          "at" => %{type: :time},
          "spot" => %{type: :point},
          "tint" => %{type: :color},
          "n" => %{type: :number},
          "label" => %{type: :text}
        },
        cells: %{"t" => Map.put(@table, :actions, actions)}
      )

    {:ok, context} =
      Macaw.Component.Context.new(mode: :live, instance: "status-t", size: {640, 400}, now: @now)

    time =
      gen all(
            s <- integer(0..4_000_000_000),
            us <- integer(0..999_999),
            precision <- integer(0..6)
          ) do
        %{
          DateTime.from_unix!(s)
          | microsecond: {us - rem(us, Integer.pow(10, 6 - precision)), precision}
        }
      end

    point = tuple({float(min: -180.0, max: 180.0), float(min: -90.0, max: 90.0)})

    color =
      map(list_of(integer(0..255), length: 4), fn bytes ->
        Macaw.Layers.Color.parse("#" <> Base.encode16(:binary.list_to_bin(bytes), case: :lower))
      end)

    check all(
            at <- time,
            spot <- point,
            tint <- color,
            n <- one_of([integer(), float()]),
            label <- string(:printable, max_length: 20)
          ) do
      value = %{"at" => at, "spot" => spot, "tint" => tint, "n" => n, "label" => label}

      [{"phx-click", "mw-event"}, {"phx-value-mw", mw}] =
        Macaw.Component.Client.event(context, "sort", value: value)

      assert {:ok, event} = State.event(v, %{"mw" => mw}, @now)
      assert event.value == value
    end
  end
end
