defmodule Macaw.StateWindowTest do
  # The standard `window` widened (spec/03 §1.2; spec/06 §3.5): a time window, a numeric
  # range and a `:point` box, each validated, read at the wire and through persistence,
  # and routed to the slots whose window field is of its kind, through macaw_data's
  # request shape.
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Macaw.{Registry, State, Surface}
  alias Macaw.Data.{Delivery, Event, Schema}
  alias Macaw.Data.Source.Description
  alias Macaw.State.Persistence.Url

  @now ~U[2026-11-16 12:00:00Z]
  @registry Registry.new!([Macaw.Builtin, Macaw.Test.SurfacePackage, Macaw.Test.StatePackage])

  defmodule Kinds do
    @moduledoc false
    # A source over fixed rows of one schema, reporting each request to `requests`.
    @behaviour Macaw.Data.Source

    defstruct [:schema, :name, rows: [], supports: [:budget], requests: nil]

    @impl true
    def describe(source, _context),
      do: Description.new(schema: source.schema, supports: source.supports)

    @impl true
    def fetch(source, request) do
      if source.requests, do: send(source.requests, {:request, source.name, request})
      Delivery.new(source.rows)
    end
  end

  defp schemas do
    %{
      "times" => Schema.new!(%{"t" => %{type: :time}, "v" => %{type: :number}}),
      "numbers" => Schema.new!(%{"x" => %{type: :number, window: true}, "v" => %{type: :number}}),
      "points" => Schema.new!(%{"pos" => %{type: :point, window: true}, "v" => %{type: :number}}),
      "plain" => Schema.new!(%{"v" => %{type: :number}, "host" => %{type: :category}})
    }
  end

  defp rows("times"), do: [%{"t" => @now, "v" => 1.0}]
  defp rows("numbers"), do: for(x <- [1, 5, 9], do: %{"x" => x, "v" => x * 1.0})

  defp rows("points"),
    do: [%{"pos" => {10.0, 10.0}, "v" => 1.0}, %{"pos" => {170.0, 0.0}, "v" => 2.0}]

  defp rows("plain"), do: [%{"v" => 1.0, "host" => "a"}]

  defp sources do
    Map.new(schemas(), fn {name, schema} ->
      supports = if name == "times", do: [:budget, :as_of], else: [:budget]

      {name,
       {%Kinds{
          schema: schema,
          name: name,
          rows: rows(name),
          supports: supports,
          requests: self()
        }, nil}}
    end)
  end

  # A brush writing `window`, and a table over each kind of source.
  defp validated do
    tables =
      for name <- ["times", "numbers", "points", "plain"],
          into: %{},
          do: {name, %{component: "macaw.table", source: name}}

    cells = Map.put(tables, "brush", %{component: "test.brush"})
    order = cells |> Map.keys() |> Enum.sort()

    {:ok, surface} = Surface.new(name: "map", layout: {:stack, order: order}, cells: cells)
    {:ok, validated} = Surface.validate(surface, @registry, sources())
    validated
  end

  defp brush(state, value) do
    {:ok, event} =
      Event.new(
        name: "brush",
        instance: "map-brush",
        value: value,
        initiator: :visitor,
        time: @now
      )

    State.apply(state, event)
  end

  defp wire(validated, value) do
    payload = JSON.encode!(%{"instance" => "map-brush", "name" => "brush", "value" => value})
    State.event(validated, %{"mw" => payload}, @now)
  end

  @box %{west: 170.0, south: -10.0, east: -170.0, north: 10.0}

  @tag verifies: "state-window-shapes"
  test "window takes a time window, a numeric range and a box, each with an optional as_of, through apply/2, the wire and persistence" do
    v = validated()
    {:ok, st} = State.new(v)
    as_of = ~U[2026-11-16 11:00:00Z]

    windows = [
      %{last: 60},
      %{from: ~U[2026-11-16 10:00:00Z], to: @now},
      %{from: 1, to: 5},
      %{from: -2.5, to: 2.5, as_of: as_of},
      %{from: 3, to: 3},
      %{box: @box},
      %{box: %{west: -10, south: -20, east: 30, north: 40}, as_of: as_of}
    ]

    for window <- windows do
      # Applied as an event's value, the state holds it as it is.
      assert {:ok, next, ["window"]} = brush(st, window)
      assert State.get(next, "window") == {:ok, window}

      # Persisted to the URL and restored, it is the same term.
      params = State.persist(next, Url, %{})
      assert {:ok, restored, []} = State.restore(st, Url, params)
      assert State.get(restored, "window") == {:ok, window}
    end

    # Read from the wire: a number from and to as they arrived, a time from ISO 8601, a box's
    # bounds by their keys.
    assert {:ok, %Event{value: %{from: 1, to: 5}}} = wire(v, %{"from" => 1, "to" => 5})

    assert {:ok, %Event{value: %{from: ~U[2026-11-16 10:00:00Z], to: @now}}} =
             wire(v, %{"from" => "2026-11-16T10:00:00Z", "to" => "2026-11-16T12:00:00Z"})

    box = %{"west" => 170.0, "south" => -10.0, "east" => -170.0, "north" => 10.0}
    assert {:ok, %Event{value: %{box: @box}} = event} = wire(v, %{"box" => box})
    assert {:ok, _state, ["window"]} = State.apply(st, event)

    # The URL's text of each new shape.
    {:ok, ranged, _} = brush(st, %{from: 1, to: 2.5})

    assert State.persist(ranged, Url, %{})["map"] == %{
             "window" => %{"from" => "1", "to" => "2.5"}
           }

    {:ok, boxed, _} = brush(st, %{box: @box})

    assert State.persist(boxed, Url, %{})["map"] == %{
             "window" => %{"box" => "170.0,-10.0,-170.0,10.0"}
           }
  end

  @tag verifies: "state-window-shapes"
  test "an inverted or mixed range, a bad box, an unknown key and no window shape are faults, the state unchanged" do
    v = validated()
    {:ok, st} = State.new(v)
    {:ok, st, _} = brush(st, %{from: 1, to: 5})

    refused = [
      %{from: 5, to: 1},
      %{from: ~U[2026-11-16 12:00:00Z], to: ~U[2026-11-16 10:00:00Z]},
      %{from: 1, to: @now},
      %{from: @now, to: 5},
      %{from: 1},
      %{from: "1", to: "5"},
      %{last: 0},
      %{box: %{@box | south: 20.0}},
      %{box: %{@box | north: 91}},
      %{box: %{@box | west: -181}},
      %{box: Map.delete(@box, :north)},
      %{box: Map.put(@box, :up, 1)},
      %{box: [170, -10, -170, 10]},
      %{box: @box, from: 1, to: 2},
      %{from: 1, to: 2, as_of: "yesterday"},
      %{zoom: 2}
    ]

    # An as_of of nil is no as_of.
    assert {:ok, last, ["window"]} = brush(st, %{last: 60, as_of: nil})
    assert State.get(last, "window") == {:ok, %{last: 60}}
    assert State.persist(last, Url, %{})["map"] == %{"window" => %{"last" => "60"}}

    for window <- refused do
      assert brush(st, window) == {:error, [{[:state, "window"], {:type, :window}}]},
             "accepted #{inspect(window)}"
    end

    assert State.get(st, "window") == {:ok, %{from: 1, to: 5}}

    # At the wire an unknown key of the window or of its box is that key's fault; whether
    # the bounds make a box is apply/2's.
    assert wire(v, %{"box" => %{"west" => 1, "up" => 2}, "zoom" => 1}) ==
             {:error, [{[:value, "box", "up"], :unknown_key}, {[:value, "zoom"], :unknown_key}]}

    assert {:ok, event} = wire(v, %{"box" => %{"west" => 1}})
    assert State.apply(st, event) == {:error, [{[:state, "window"], {:type, :window}}]}

    # Persisted text that is no window is dropped by restore/3, the rest restored.
    for text <- [%{"box" => "1,2,3"}, %{"box" => "a,b,c,d"}, %{"from" => "5", "to" => "1"}] do
      assert {:ok, restored, [{[:state, "window"], {:type, :window}}]} =
               State.restore(st, Url, %{"map" => %{"window" => text}})

      assert restored.values == st.values
    end
  end

  defp bound_term do
    one_of([
      integer(),
      float(min: -200.0, max: 200.0),
      constant(@now),
      constant(nil),
      string(:alphanumeric, max_length: 3),
      optional_map(%{
        west: float(min: -200.0, max: 200.0),
        south: float(min: -100.0, max: 100.0),
        east: float(min: -200.0, max: 200.0),
        north: float(min: -100.0, max: 100.0),
        up: integer()
      })
    ])
  end

  defp named(delivery) do
    {:ok, rows} = Delivery.named_rows(delivery)
    rows
  end

  @tag verifies: "state-window-shapes"
  property "over generated windows apply/2 never raises and holds only a window" do
    v = validated()
    {:ok, st} = State.new(v)

    check all(
            window <-
              optional_map(%{
                from: bound_term(),
                to: bound_term(),
                last: bound_term(),
                box: bound_term(),
                as_of: bound_term()
              }),
            max_runs: 300
          ) do
      case brush(st, window) do
        {:ok, next, _changed} ->
          # An as_of of nil is no as_of: the window is held without it.
          {:ok, held} = State.get(next, "window")
          assert held == if(window[:as_of] == nil, do: Map.delete(window, :as_of), else: window)
          assert {:ok, _restored, []} = State.restore(st, Url, State.persist(next, Url, %{}))

        {:error, faults} ->
          assert faults == [{[:state, "window"], {:type, :window}}]
      end
    end
  end

  defp requests(v, window) do
    {:ok, st} = State.new(v)
    {:ok, st, _} = brush(st, window)
    {:ok, readers} = Surface.readers(v, sources: sources(), now: @now, ceiling: 1_000, state: st)

    Map.new(readers, fn %{cell: cell, reader: {:source, _name, request}} ->
      {cell, {request.window, request.box, request.as_of}}
    end)
  end

  @tag verifies: ["fetch-window-kinds", "state-affected"]
  test "a time window reaches a :time window field's request as window, a numeric range a :number field's as window and a box a :point field's as box" do
    v = validated()
    as_of = ~U[2026-11-16 11:00:00Z]
    none = {nil, nil, nil}

    assert requests(v, %{last: 60, as_of: as_of}) == %{
             "times" => {[~U[2026-11-16 11:59:00.000Z], @now], nil, as_of},
             "numbers" => none,
             "points" => none,
             "plain" => none
           }

    # as_of goes with the window only where the source supports it.
    assert requests(v, %{from: 1, to: 5, as_of: as_of}) == %{
             "times" => none,
             "numbers" => {[1, 5], nil, nil},
             "points" => none,
             "plain" => none
           }

    assert requests(v, %{box: @box}) == %{
             "times" => none,
             "numbers" => none,
             "points" => {nil, @box, nil},
             "plain" => none
           }

    # Every slot with a window field is affected by a change, whichever kind it held; a slot
    # with none is not.
    {:ok, st} = State.new(v)

    assert State.affected(st, ["window"]) == %{
             fetch: [{"numbers", "rows"}, {"points", "rows"}, {"times", "rows"}],
             render: ["numbers", "points", "times"]
           }
  end

  @tag verifies: "fetch-window-kinds"
  test "the requests pool and finish through macaw_data as asked" do
    v = validated()
    {:ok, st} = State.new(v)
    fetch = &Surface.fetch(v, sources: sources(), now: @now, ceiling: 1_000, state: &1)

    {:ok, ranged, _} = brush(st, %{from: 2, to: 9})
    fetched = fetch.(ranged)
    assert_received {:request, "numbers", %{window: [2, 9], box: nil}}
    numbers = fetched["numbers"].deliveries["rows"]
    assert named(numbers) |> Enum.map(& &1["x"]) == [5, 9]
    assert numbers.served.window == [2, 9]

    # A box across the antimeridian keeps the positions inside it, finished by macaw_data.
    {:ok, boxed, _} = brush(st, %{box: @box})
    fetched = fetch.(boxed)
    assert_received {:request, "points", %{window: nil, box: @box}}
    points = fetched["points"].deliveries["rows"]
    assert named(points) |> Enum.map(& &1["pos"]) == [{170.0, 0.0}]
    assert points.served.window == @box

    # A slot of another kind is asked no window and delivered whole.
    assert length(named(fetched["numbers"].deliveries["rows"])) == 3
    assert fetched["plain"].drawn == :live
  end
end
