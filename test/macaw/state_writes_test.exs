defmodule Macaw.StateWritesTest do
  # The states an event's actions would write (spec/03 §1.5, #397): read from the cell's
  # entry by instance id, never applied, and agreeing with what apply/3 changes.
  # Not async: a count of reductions wants no other test loading code.
  use ExUnit.Case
  use ExUnitProperties

  alias Macaw.{Registry, State, Surface}
  alias Macaw.Data.Event
  alias Macaw.Test.Rows

  @now ~U[2026-11-18 12:00:00Z]
  @registry Registry.new!([Macaw.Builtin, Macaw.Test.StatePackage])

  # One held source of each held scope, the shared one a category with values.
  @state %{
    "sort" => %{type: :text},
    "filter" => %{type: :category, values: ["a", "b"], initial: "a", scope: :page},
    "scroll" => %{type: :number, scope: :region},
    "menu" => %{type: :text, scope: :session},
    "measures" => %{type: :category, values: ["metric", "imperial"], scope: :viewer},
    "pick" => %{type: :text, scope: :shared}
  }

  @held Map.keys(@state)
  @instances %{page: "/p/exio", region: "sidebar", session: "visit-1", viewer: "viewer-7"}

  defp state(cells) do
    {:ok, surface} =
      Surface.new(
        name: "status",
        state: @state,
        cells: cells,
        layout: {:stack, order: cells |> Map.keys() |> Enum.sort()}
      )

    {:ok, validated} =
      Surface.validate(surface, @registry, %{"services" => {%Rows{name: "services"}, nil}})

    {:ok, state} = State.new(validated, instances: @instances)
    state
  end

  defp table(fields),
    do:
      Map.merge(
        %{component: "macaw.table", source: "services", settings: %{"identity" => "host"}},
        Map.new(fields)
      )

  defp event(instance, name, value \\ nil, identity \\ nil) do
    {:ok, event} =
      Event.new(
        name: name,
        instance: instance,
        value: value,
        identity: identity,
        initiator: :visitor,
        time: @now
      )

    event
  end

  defp set(on, name, path \\ nil),
    do: %{on: on, set: name, value: {:event, path || [:value, name]}}

  @tag verifies: "state-writes"
  test "a set, a per-cell sort and several actions on one event, in declared order" do
    state =
      state(%{
        "one" => table(actions: [set("sort", "menu")]),
        "many" =>
          table(
            actions: [
              set("sort", "pick"),
              set("select", "scroll", :value),
              set("sort", "menu"),
              set("sort", "measures"),
              set("sort", "pick")
            ]
          ),
        "plain" => table([])
      })

    # One set, by its identity.
    assert State.writes(state, event("status-one", "sort")) ==
             {:ok, [{:session, "visit-1", "menu"}]}

    # Several on one event, in declared order, a state set twice once; the other event's
    # action is not among them.
    assert State.writes(state, event("status-many", "sort")) ==
             {:ok,
              [
                {:shared, "status", "pick"},
                {:session, "visit-1", "menu"},
                {:viewer, "viewer-7", "measures"}
              ]}

    assert State.writes(state, event("status-many", "select", 3, %{"host" => "a"})) ==
             {:ok, [{:region, "sidebar", "scroll"}]}

    # A table with no actions declared sorts by its implicit per-cell state.
    assert State.writes(state, event("status-plain", "sort", %{"sort" => "v"})) ==
             {:ok, [{:surface, "status", "plain.sort"}, {:surface, "status", "plain.order"}]}

    sorted = %{"sort" => "v", "order" => "asc"}
    {:ok, _state, changed} = State.apply(state, event("status-plain", "sort", sorted))
    assert changed == ["plain.sort"]
  end

  @tag verifies: "state-writes"
  test "an event setting nothing answers [], and one no cell declares is a fault by path" do
    state =
      state(%{
        "off" => table(actions: []),
        "brush" => %{component: "test.brush"}
      })

    assert State.writes(state, event("status-off", "sort", %{"sort" => "v"})) == {:ok, []}

    # A brush writes the standard window, which is no action.
    window = %{last: 60}
    assert State.writes(state, event("status-brush", "brush", window)) == {:ok, []}
    assert {:ok, _state, ["window"]} = State.apply(state, event("status-brush", "brush", window))

    assert State.writes(state, event("status-nope", "sort")) ==
             {:error, [{[:instance], {:unknown_instance, "status-nope"}}]}

    assert State.writes(state, event("status-brush", "sort")) ==
             {:error, [{[:name], {:undeclared, "sort"}}]}
  end

  # A cell of each way an event writes: a table with generated actions on its two events,
  # one with its implicit per-cell sort, one with no actions and a brush.
  defp cell do
    action =
      gen all(
            on <- member_of(["sort", "select"]),
            name <- member_of(@held),
            path <- member_of([nil, :value, [:value, "other"]])
          ) do
        set(on, name, path)
      end

    one_of([
      map(list_of(action, max_length: 4), &table(actions: &1)),
      constant(table([])),
      constant(%{component: "macaw.table", source: "services"}),
      constant(%{component: "test.brush"})
    ])
  end

  defp value do
    one_of([
      constant(nil),
      member_of(["v", "a", "metric", 3]),
      fixed_map(%{
        "sort" => member_of(["v", "w", nil]),
        "order" => member_of(["asc", "desc", "up"]),
        "filter" => member_of(["a", "b", "c"]),
        "scroll" => member_of([1, 2.5, "x"]),
        "menu" => member_of(["open", "shut"]),
        "measures" => member_of(["metric", "imperial"]),
        "pick" => member_of(["p", "q"])
      }),
      constant(%{last: 60})
    ])
  end

  @tag verifies: "state-writes"
  property "it agrees with what apply/3 changes, whatever the event's values" do
    check all(
            cells <- list_of(cell(), min_length: 1, max_length: 4),
            instance <- integer(0..4),
            name <- member_of(["sort", "select", "brush", "drag"]),
            value <- value(),
            other <- value(),
            identity <- member_of([nil, %{"host" => "a"}]),
            scopes <- list_of(member_of(State.held_scopes()), max_length: 6),
            max_runs: 300
          ) do
      state = cells |> Enum.with_index() |> Map.new(fn {c, i} -> {"c#{i}", c} end) |> state()
      event = event("status-c#{instance}", name, value, identity)
      scopes = Enum.uniq(scopes)
      applied = State.apply(state, event, scopes: scopes)

      case State.writes(state, event) do
        {:error, faults} ->
          assert applied == {:error, faults}

        {:ok, written} ->
          assert written == Enum.uniq(written)
          assert State.writes(state, %{event | value: other}) == {:ok, written}
          for {_s, _i, n} = id <- written, do: assert(State.identity(state, n) == {:ok, id})

          with {:ok, _state, changed} <- applied do
            for name <- changed -- State.standard() do
              assert {scope, _instance, ^name} = List.keyfind(written, name, 2)
              assert scope in scopes
            end
          end
      end
    end
  end

  # A surface of `n` tables, each sorting by a click that sets `menu` and `pick`.
  defp wide(n) do
    actions = [set("sort", "menu"), set("sort", "pick")]
    state(Map.new(1..n, &{"t#{&1}", table(actions: actions)}))
  end

  # The least of several counts of one call's reductions, each in a process of its own whose
  # heap already holds what the call allocates, so no collection is counted.
  defp reductions(fun) do
    for _run <- 1..5 do
      parent = self()

      {pid, monitor} =
        :erlang.spawn_opt(
          fn ->
            {:reductions, before} = Process.info(self(), :reductions)
            result = fun.()
            {:reductions, after_} = Process.info(self(), :reductions)
            send(parent, {self(), after_ - before, result})
          end,
          [:monitor, min_heap_size: 100_000]
        )

      receive do
        {^pid, work, _result} ->
          receive do: ({:DOWN, ^monitor, :process, ^pid, _reason} -> :ok)
          work
      end
    end
    |> Enum.min()
  end

  @tag verifies: "state-writes-indexed"
  test "one event's writes cost the same reductions on 10 cells as on 1,000" do
    small = wide(10)
    large = wide(1_000)
    event = event("status-t7", "sort", %{"menu" => "open"})
    written = {:ok, [{:session, "visit-1", "menu"}, {:shared, "status", "pick"}]}

    assert State.writes(small, event) == written
    assert State.writes(large, event) == written

    few = reductions(fn -> State.writes(small, event) end)
    many = reductions(fn -> State.writes(large, event) end)

    assert many <= few * 1.1,
           "one event's writes cost #{many} reductions on 1,000 cells, #{few} on 10"

    # Measured 2026-11-18: 63 reductions on 1,000 cells; the bound is about twice it.
    assert many <= 130, "one event's writes cost #{many} reductions on 1,000 cells"
  end
end
