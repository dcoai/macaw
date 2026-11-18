defmodule Macaw.StatePutGivenTest do
  # Macaw.State.put/2 costs the values it's given (spec/03 §1.5, #436): each given value is
  # judged by its source and put by its name, and the changed names come from the given
  # ones, so no put walks every state the surface holds. Not async: a count of reductions
  # wants no other test loading code.
  use ExUnit.Case, async: false
  use ExUnitProperties

  alias Macaw.{Registry, State, Surface}
  alias Macaw.State.{Apply, Bound}
  alias Macaw.Test.{Rows, Work}

  @registry Registry.new!([Macaw.Builtin])
  @params %{"agg" => %{type: :category, values: ["max", "mean"], default: "mean"}}
  @agg %{type: :category, values: ["max", "mean"], initial: "max", scope: :page}

  # A surface of the declared states, `agg` among them bound into a request param.
  defp state(declared) do
    {:ok, surface} =
      Surface.new(
        name: "status",
        layout: {:stack, order: ["t"]},
        state: Map.put(declared, "agg", @agg),
        cells: %{
          "t" => %{
            component: "macaw.table",
            source: "services",
            params: %{"agg" => {:state, "agg"}}
          }
        }
      )

    sources = %{"services" => {%Rows{params: @params, name: "services"}, nil}}
    {:ok, validated} = Surface.validate(surface, @registry, sources)
    {:ok, state} = State.new(validated)
    state
  end

  defp numbers(n), do: Map.new(1..n, &{"s#{&1}", %{type: :number, initial: 0}})

  # put/2 as it was before #436: every value judged and put in name order, then the changed
  # names read from a walk of every state the surface holds.
  defp walked(state, given) when is_map(given) and not is_struct(given) do
    {values, dropped} =
      given
      |> Enum.sort()
      |> Enum.reduce({state.values, []}, fn {name, value}, {values, dropped} ->
        at = [:state, name]

        with {:held, true} <- {:held, not Apply.local?(state, name)},
             {:known, true} <- {:known, is_binary(name) and Map.has_key?(values, name)},
             {:judge, {:ok, judged}} <- {:judge, Apply.judge(state, name, value)},
             next = Map.put(values, name, judged),
             {:params, []} <- {:params, Bound.param_faults(state.params, next, [name])} do
          {next, dropped}
        else
          {:held, false} -> {values, [{at, {:local_state, name}} | dropped]}
          {:known, false} -> {values, [{at, {:unknown_state, name}} | dropped]}
          {:judge, {:error, reason}} -> {values, [{at, reason} | dropped]}
          {:params, faults} -> {values, Enum.reverse(faults) ++ dropped}
        end
      end)

    changed = for {name, value} <- values, Map.fetch!(state.values, name) != value, do: name
    {:ok, %{state | values: values}, Enum.sort(changed), Enum.reverse(dropped)}
  end

  defp walked(state, _other), do: {:ok, state, [], [{[:state], {:type, :map}}]}

  defp entry do
    gen all(
          type <- member_of([:number, :text, :category]),
          scope <- member_of(State.scopes())
        ) do
      case type do
        :category -> %{type: :category, values: ["a", "b", "c"], scope: scope}
        other -> %{type: other, scope: scope}
      end
    end
  end

  defp value,
    do:
      one_of([
        member_of(["a", "b", "c", "max", "mean", "sum", "", "dark", "UTC", "metric"]),
        integer(-3..3),
        float(min: -1.0, max: 1.0),
        member_of([nil, true, :atom, [1], %{"host" => "h1"}, %{}])
      ])

  @tag verifies: "state-put-given"
  property "put/2 answers as the walk of every held state did, over generated states and owner values" do
    check all(
            declared <-
              map(
                list_of(tuple({member_of(~w(s1 s2 s3 s4 s5 s6)), entry()}), max_length: 6),
                &Map.new/1
              ),
            names <- constant(Map.keys(declared)),
            given <-
              map(
                list_of(
                  tuple(
                    {one_of([
                       member_of(names ++ ["agg", "selection", "window", "theme", "units"]),
                       member_of(["nope", :atom, 7])
                     ]), value()}
                  ),
                  max_length: 6
                ),
                &Map.new/1
              ),
            whole <- frequency([{9, constant(true)}, {1, constant(false)}])
          ) do
      state = state(declared)
      # Values that aren't a map put nothing, as before.
      given = if whole, do: given, else: Enum.to_list(given)
      assert State.put(state, given) == walked(state, given)
    end
  end

  # Measured 2026-11-18, Macaw.Test.Work: one value put cost 147 reductions on 5 states,
  # 651 on 50 and 5,151 on 500, nearly all of it the walk answering the changed names;
  # 60 on each once the changed names come from the given ones.
  @tag verifies: "state-put-given"
  test "one value put costs the same reductions on a surface of 5 states and of 500" do
    few = state(numbers(5))
    many = state(numbers(500))
    given = %{"s1" => 7}

    assert {:ok, _put, ["s1"], []} = State.put(few, given)
    assert {:ok, _put, ["s1"], []} = State.put(many, given)

    {small, _answer} = Work.reductions(fn -> State.put(few, given) end)
    {large, _answer} = Work.reductions(fn -> State.put(many, given) end)

    assert large <= small + 20,
           "one value put cost #{large} reductions on 500 states, #{small} on 5"
  end
end
