defmodule Macaw.StateAffectedTest do
  # What a change makes stale, read from the reader index the validated surface carries
  # (spec/03 §1.5): the same answer as a walk of every reader, at the cost of the changed
  # names' readers. Not async: a count of reductions wants no other test loading code.
  use ExUnit.Case
  use ExUnitProperties

  alias Macaw.{Registry, State, Surface}
  alias Macaw.Data.Schema
  alias Macaw.Test.Rows

  @registry Registry.new!([Macaw.Builtin, Macaw.Test.SurfacePackage, Macaw.Test.StatePackage])
  @params %{"agg" => %{type: :category, values: ["max", "mean"], default: "mean"}}

  @states %{
    "s0" => %{type: :text, initial: "v"},
    "s1" => %{type: :text},
    "a0" => %{type: :category, values: ["max", "mean"], initial: "max"},
    "a1" => %{type: :category, values: ["max", "mean"]},
    "n0" => %{type: :number},
    "n1" => %{type: :number, initial: 2},
    "level" => %{type: :number}
  }

  defp sources do
    plain = Schema.new!(%{"v" => %{type: :number}, "host" => %{type: :category, identity: true}})

    %{
      "services" => {%Rows{params: @params, name: "services"}, nil},
      "plain" => {%Rows{schema: plain, name: "plain"}, nil}
    }
  end

  defp validated(cells, order) do
    {:ok, surface} =
      Surface.new(name: "status", state: @states, cells: cells, layout: {:stack, order: order})

    {:ok, validated} = Surface.validate(surface, @registry, sources())
    validated
  end

  # A cell of each way a state is read: a table's sort setting, a table's request param, a
  # slot bound to a state, a contained cell's setting, a table over a source with no time
  # field, a component reading nothing, a table reading two.
  defp cell do
    one_of([
      map(member_of(["s0", "s1"]), &table(settings: %{"sort" => {:state, &1}})),
      map(member_of(["a0", "a1"]), &table(params: %{"agg" => {:state, &1}})),
      map(
        member_of(["n0", "n1"]),
        &%{component: "test.counter", slots: %{"rows" => %{source: {:state, &1}}}}
      ),
      map(
        member_of(["n0", "n1", "level"]),
        &%{component: "test.dial", settings: %{"level" => {:state, &1}}}
      ),
      map(
        tuple({member_of(["n0", "n1", "level"]), member_of(["n0", "n1"])}),
        fn {limit, page} ->
          %{
            component: "test.pager",
            source: "plain",
            settings: %{"limit" => {:state, limit}, "page" => {:state, page}}
          }
        end
      ),
      constant(%{component: "macaw.table", source: "plain"}),
      constant(%{component: "test.brush"}),
      map(
        tuple({member_of(["s0", "s1"]), member_of(["a0", "a1"])}),
        fn {s, a} ->
          table(settings: %{"sort" => {:state, s}}, params: %{"agg" => {:state, a}})
        end
      ),
      constant(table([]))
    ])
  end

  defp table(fields),
    do: Map.merge(%{component: "macaw.table", source: "services"}, Map.new(fields))

  defp surface do
    gen all(
          kinds <- list_of(cell(), min_length: 1, max_length: 8),
          reversed <- boolean()
        ) do
      cells = kinds |> Enum.with_index() |> Map.new(fn {cell, i} -> {"c#{i}", cell} end)
      order = for i <- 0..(length(kinds) - 1), do: "c#{i}"
      validated(cells, if(reversed, do: Enum.reverse(order), else: order))
    end
  end

  # The walk affected/2 was before the index (0.5.0): every reader of the surface, cell by
  # cell in reading order, each slot fetched when its params, its cell's settings or its
  # own binding read a changed name (a setting only where the slot's request reads it,
  # #441), or `window` changed and its source has a `:time` window field; each cell
  # rendered when a setting reads one or a slot of it is fetched.
  defp walk(validated, state, names) do
    names = Enum.filter(names, &Map.has_key?(State.values(state), &1))

    reads =
      for cell <- validated.order do
        built = Map.fetch!(validated.cells, cell)

        slots =
          for {slot, binding} <- Enum.sort(built.slots) do
            {bound, windowed} =
              case binding.source do
                {:state, name} -> {name, false}
                _source -> {nil, time_window?(binding.description.schema)}
              end

            # The settings the slot's request reads: those its component names, else all.
            requested =
              for {param, name} <- built.bound,
                  Macaw.RequestReads.reads?(built.module, slot, param),
                  do: name

            %{
              slot: slot,
              params: Map.values(binding.bound),
              requested: requested,
              state: bound,
              windowed: windowed
            }
          end

        # The selection is handed to a cell, pure or contained, whose slots' sources
        # declare identity fields (spec/03 §1.7, §1.7.7).
        identity =
          Enum.any?(built.slots, fn {_slot, binding} ->
            Enum.any?(binding.description.schema.fields, fn {_f, d} -> d[:identity] == true end)
          end)

        %{cell: cell, settings: Map.values(built.bound), slots: slots, identity: identity}
      end

    fetch =
      for %{cell: cell, slots: slots} <- reads,
          slot <- slots,
          Enum.any?(slot.params ++ slot.requested, &(&1 in names)) or slot.state in names or
            ("window" in names and slot.windowed),
          do: {cell, slot.slot}

    render =
      for %{cell: cell, settings: settings, identity: identity} <- reads,
          Enum.any?(settings, &(&1 in names)) or List.keymember?(fetch, cell, 0) or
            Enum.any?(State.preferences(), &(&1 in names)) or
            ("selection" in names and identity),
          do: cell

    %{fetch: fetch, render: render}
  end

  defp time_window?(schema) do
    case Schema.window_field(schema) do
      nil -> false
      field -> schema.fields[field].type == :time
    end
  end

  @tag verifies: "state-affected-indexed"
  property "affected/2 answers as the walk of every reader, over generated surfaces and changes" do
    check all(
            validated <- surface(),
            picks <- list_of(integer(0..100), max_length: 5),
            max_runs: 200
          ) do
      {:ok, state} = State.new(validated)
      known = state |> State.values() |> Map.keys() |> Enum.sort()
      pool = known ++ ["nope"]
      names = for i <- picks, do: Enum.at(pool, rem(i, length(pool)))

      assert State.affected(state, names) == walk(validated, state, names)

      for name <- pool do
        assert State.affected(state, [name]) == walk(validated, state, [name])
      end

      assert State.affected(state, known) == walk(validated, state, known)
    end
  end

  # A surface of `n` cells: one dial whose level is bound to `level`, and `n - 1` tables,
  # each reading its own per-cell sort and order and the window, none reading `level`.
  defp wide(n) do
    tables = Map.new(1..(n - 1), &{"t#{&1}", table([])})

    cells =
      Map.put(tables, "dial", %{component: "test.dial", settings: %{"level" => {:state, "level"}}})

    order = ["dial" | for(i <- 1..(n - 1), do: "t#{i}")]
    {:ok, state} = State.new(validated(cells, order))
    state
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

  @tag verifies: "state-affected-indexed"
  test "one changed name costs the same reductions on 10 cells as on 1,000" do
    small = wide(10)
    large = wide(1_000)

    assert State.affected(small, ["level"]) == %{fetch: [], render: ["dial"]}
    assert State.affected(large, ["level"]) == %{fetch: [], render: ["dial"]}

    assert State.affected(large, ["t7.sort"]) == %{fetch: [{"t7", "rows"}], render: ["t7"]}

    for names <- [["level"], ["t7.sort"], ["level", "t7.sort"]] do
      few = reductions(fn -> State.affected(small, names) end)
      many = reductions(fn -> State.affected(large, names) end)

      assert many <= few * 1.1,
             "#{inspect(names)} cost #{many} reductions on 1,000 cells and #{few} on 10"

      assert many <= 200, "#{inspect(names)} cost #{many} reductions on 1,000 cells"
    end
  end
end
