defmodule Macaw.StateEventCostTest do
  # Reading one event through the cell index the validated surface carries (spec/03 §1.6):
  # the same answer as reading it on a surface of its cell alone, at the cost of that cell.
  # Not async: a count of reductions wants no other test loading code.
  use ExUnit.Case
  use ExUnitProperties

  alias Macaw.{Registry, State, Surface}
  alias Macaw.Data.Schema
  alias Macaw.Test.Rows

  @now ~U[2026-11-10 12:00:00Z]
  @registry Registry.new!([Macaw.Builtin, Macaw.Test.SurfacePackage, Macaw.Test.StatePackage])
  @params %{"agg" => %{type: :category, values: ["max", "mean"], default: "mean"}}

  @states %{
    "sort" => %{type: :text},
    "at" => %{type: :time},
    "spot" => %{type: :point}
  }

  defp sources do
    plain = Schema.new!(%{"v" => %{type: :number}, "host" => %{type: :category, identity: true}})

    %{
      "services" => {%Rows{params: @params, name: "services"}, nil},
      "plain" => {%Rows{schema: plain, name: "plain"}, nil}
    }
  end

  defp validated(cells) do
    order = cells |> Map.keys() |> Enum.sort()

    {:ok, surface} =
      Surface.new(name: "status", state: @states, cells: cells, layout: {:stack, order: order})

    {:ok, validated} = Surface.validate(surface, @registry, sources())
    validated
  end

  defp table(fields),
    do: Map.merge(%{component: "macaw.table", source: "services"}, Map.new(fields))

  # A cell of each way an event is read: a table whose actions set a text, a time and a
  # point from its sort value, a table writing the selection with an action setting a
  # time from it, a brush writing the window, a table over a source with an identity
  # field, and a component declaring no events.
  defp cell do
    member_of([
      table(
        actions: [
          %{on: "sort", set: "sort", value: {:event, [:value, "sort"]}},
          %{on: "sort", set: "at", value: {:event, [:value, "at"]}},
          %{on: "sort", set: "spot", value: {:event, :value}}
        ]
      ),
      table(
        settings: %{"identity" => "host"},
        actions: [%{on: "select", set: "at", value: {:event, :value}}]
      ),
      %{component: "test.brush"},
      %{component: "macaw.table", source: "plain"},
      %{component: "test.counter", slots: %{"rows" => %{source: "services"}}},
      table([])
    ])
  end

  defp json_value do
    one_of([
      constant(nil),
      member_of(["v", "2026-11-10T13:00:00+01:00", "noon"]),
      constant([1.5, 2]),
      constant(%{"sort" => "v", "at" => "2026-11-10T13:00:00+01:00"}),
      constant(%{"sort" => "v", "at" => "noon"}),
      constant(%{"last" => 60}),
      constant(%{"from" => "2026-11-10T11:00:00Z", "to" => "2026-11-10T12:00:00Z"}),
      constant(%{"box" => %{"west" => 1, "up" => 2}})
    ])
  end

  defp payload(instances) do
    gen all(
          instance <- member_of(instances ++ ["status-nope"]),
          name <- member_of(["sort", "select", "brush", "drag"]),
          value <- json_value(),
          identity <- member_of([nil, %{"host" => "a"}, %{"v" => 1}, [1]]),
          keep <- list_of(member_of(~w(value identity)), max_length: 2)
        ) do
      %{"instance" => instance, "name" => name, "value" => value, "identity" => identity}
      |> Map.take(["instance", "name" | keep])
    end
  end

  @tag verifies: "state-event-indexed"
  property "event/3 answers as on a surface of the event's cell alone, over generated events" do
    check all(
            kinds <- list_of(cell(), min_length: 1, max_length: 6),
            payloads <- list_of(payload(for(i <- 0..5, do: "status-c#{i}")), length: 8),
            max_runs: 100
          ) do
      cells = kinds |> Enum.with_index() |> Map.new(fn {cell, i} -> {"c#{i}", cell} end)
      full = validated(cells)

      for payload <- payloads do
        params = %{"mw" => JSON.encode!(payload)}
        answer = State.event(full, params, @now)
        "status-" <> cell = payload["instance"]

        case Map.fetch(cells, cell) do
          {:ok, built} ->
            # The cell alone, validated as its own surface, and as macaw_live routed it.
            alone = validated(%{cell => built})
            routed = %{full | cells: Map.take(full.cells, [cell])}
            assert answer == State.event(alone, params, @now)
            assert answer == State.event(routed, params, @now)

          :error ->
            assert match?({:error, faults} when is_list(faults), answer)

            if Map.has_key?(payload, "name") do
              assert {[:instance], {:unknown_instance, payload["instance"]}} in elem(answer, 1)
            end
        end
      end
    end
  end

  # A surface of `n` tables, each sorting by a click that sets `sort` and `at`.
  defp wide(n) do
    actions = [
      %{on: "sort", set: "sort", value: {:event, [:value, "sort"]}},
      %{on: "sort", set: "at", value: {:event, [:value, "at"]}}
    ]

    validated(Map.new(1..n, &{"t#{&1}", table(actions: actions)}))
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

  @tag verifies: "state-event-indexed"
  test "one event costs the same reductions on 10 cells as on 400, and as its cell alone" do
    small = wide(10)
    large = wide(400)

    params = %{
      "mw" =>
        JSON.encode!(%{
          "instance" => "status-t7",
          "name" => "sort",
          "value" => %{"sort" => "v", "at" => "2026-11-10T13:00:00+01:00"}
        })
    }

    assert {:ok, event} = State.event(large, params, @now)
    assert event.value == %{"sort" => "v", "at" => ~U[2026-11-10 12:00:00Z]}
    assert State.event(small, params, @now) == {:ok, event}

    few = reductions(fn -> State.event(small, params, @now) end)
    many = reductions(fn -> State.event(large, params, @now) end)

    # The cell alone, as macaw_live routes it to stay off the surface's other cells.
    routed = %{large | cells: Map.take(large.cells, ["t7"])}
    alone = reductions(fn -> State.event(routed, params, @now) end)

    assert many <= few * 1.1, "one event cost #{many} reductions on 400 cells and #{few} on 10"
    assert many <= alone * 1.1, "one event cost #{many} reductions on 400 cells, #{alone} alone"
  end
end
