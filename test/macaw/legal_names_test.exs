defmodule Macaw.LegalNamesTest do
  # The request-time check of chosen names (spec/07 §2.2, #456): legal/3 with `names:`
  # answers legal/2's values of those states only, at the cost of their sources alone.
  # Not async: a count of reductions wants no other test loading code.
  use ExUnit.Case, async: false
  use ExUnitProperties

  alias Macaw.Surface
  alias Macaw.Test.{Rows, Work}

  @now ~U[2026-11-18 12:05:00Z]

  defp registry, do: Macaw.Registry.new!([Macaw.Builtin])

  # legal/3 is defined, asserted first, so a run without it fails on an assertion.
  defp defined! do
    Code.ensure_loaded!(Surface)
    assert function_exported?(Surface, :legal, 3), "Macaw.Surface.legal/3 is not defined"
  end

  defp validated(state, sources) do
    surface =
      Surface.build!("status",
        state: state,
        cells: [{"macaw.table", name: "services", source: "services"}]
      )

    {:ok, validated} = Surface.validate(surface, registry(), sources)
    validated
  end

  defp rows(hosts),
    do:
      for(
        {host, i} <- Enum.with_index(hosts),
        do: %{"t" => DateTime.add(@now, -i), "v" => i, "host" => host}
      )

  # `n` states, each over its own source, `"s<i>"` over `"src<i>".host`, plus the table's
  # source, each source reporting its fetches, its schema declaring its hosts when
  # `declared` (so it is read with no fetch, in the caller).
  defp many(n, declared) do
    schema =
      if declared,
        do:
          Macaw.Data.Schema.new!(%{
            "t" => %{type: :time},
            "v" => %{type: :number},
            "host" => %{type: :category, values: ["a", "b"]}
          })

    sources =
      Map.new(0..n, fn i ->
        name = if i == 0, do: "services", else: "src#{i}"
        {name, {%Rows{rows: rows(["a", "b"]), name: name, notify: self(), schema: schema}, nil}}
      end)

    state =
      Map.new(1..n, fn i -> {"s#{i}", %{type: :category, values_from: "src#{i}.host"}} end)

    {validated(state, sources), sources}
  end

  # The sources fetched since the last call, in order.
  defp fetched(names \\ []) do
    receive do
      {:fetched, name, _budget, _params} -> fetched([name | names])
    after
      0 -> Enum.reverse(names)
    end
  end

  @tag verifies: "values-from-names"
  property "each name's legal/3 answer is legal/2's for that name, a state with no values_from none" do
    defined!()
    hosts = member_of(["api", "web", "db", :cache, nil])
    fields = member_of(["services.host", "tiers.host", nil])

    check all(
            served <- list_of(hosts, max_length: 8),
            tiers <- list_of(hosts, max_length: 8),
            declared <- list_of(tuple({member_of(~w(a b c d e)), fields}), max_length: 6),
            asked <- list_of(member_of(~w(a b c d e)), max_length: 6),
            max_runs: 100
          ) do
      sources = %{
        "services" => {%Rows{rows: rows(served)}, nil},
        "tiers" => {%Rows{rows: rows(tiers), name: "tiers"}, nil}
      }

      state =
        Map.new(declared, fn
          {name, nil} -> {name, %{type: :category}}
          {name, from} -> {name, %{type: :category, values_from: from}}
        end)

      v = validated(state, sources)
      env = [sources: sources, now: @now]
      {:ok, all} = Surface.legal(v, env)

      for name <- Map.keys(state) do
        assert Surface.legal(v, env, names: [name]) == {:ok, Map.take(all, [name])}
      end

      known = Enum.filter(asked, &is_map_key(state, &1))
      assert Surface.legal(v, env, names: known) == {:ok, Map.take(all, known)}
      assert Surface.legal(v, env, names: Map.keys(state)) == {:ok, all}
      assert Surface.legal(v, env, []) == {:ok, all}
    end
  end

  @tag verifies: "values-from-names"
  test "a fault reading a state is legal/3's only for a name that asks for it" do
    defined!()

    sources = %{
      "services" => {%Rows{rows: rows(["api"])}, nil},
      "down" => {%Rows{rows: rows(["x"]), name: "down", mode: :error}, nil}
    }

    v =
      validated(
        %{
          "host" => %{type: :category, values_from: "services.host"},
          "gone" => %{type: :category, values_from: "down.host"}
        },
        sources
      )

    env = [sources: sources, now: @now]
    fault = {[:state, "gone", :values_from], {:unavailable, :down}}

    assert Surface.legal(v, env) == {:error, [fault]}
    assert Surface.legal(v, env, names: ["host"]) == {:ok, %{"host" => MapSet.new(["api"])}}
    assert Surface.legal(v, env, names: ["gone", "host"]) == {:error, [fault]}
    assert Surface.legal(v, env, names: []) == {:ok, %{}}
  end

  @tag verifies: "values-from-names"
  test "an unknown name and bad options are faults by key, with the env's at once" do
    defined!()
    sources = %{"services" => {%Rows{rows: rows(["api"])}, nil}}
    v = validated(%{"host" => %{type: :category, values_from: "services.host"}}, sources)
    env = [sources: sources, now: @now]

    assert Surface.legal(v, env, names: ["host", "nope", :atom]) ==
             {:error,
              Macaw.Layers.Fault.sort([
                {[:names], {:unknown_state, "nope"}},
                {[:names], {:unknown_state, :atom}}
              ])}

    assert Surface.legal(v, env, names: "host") == {:error, [{[:names], {:type, :list}}]}
    assert Surface.legal(v, env, only: ["host"]) == {:error, [{[:only], :unknown_key}]}

    assert Surface.legal(v, env, names: ["host"], names: ["host"]) ==
             {:error, [{[:names], :duplicate}]}

    assert Surface.legal(v, env, :names) == {:error, [{[], {:type, :keyword}}]}
    assert Surface.legal(v, env, [:names]) == {:error, [{[], {:type, :keyword}}]}

    assert Surface.legal(v, [now: @now], names: ["nope"]) ==
             {:error, [{[:names], {:unknown_state, "nope"}}, {[:sources], :required}]}
  end

  @tag verifies: "values-from-names"
  test "a standard state and a preference an action may write are names that answer no entry and read nothing" do
    defined!()
    sources = %{"services" => {%Rows{rows: rows(["api"]), name: "services", notify: self()}, nil}}
    v = validated(%{"host" => %{type: :category, values_from: "services.host"}}, sources)
    env = [sources: sources, now: @now]
    _ = fetched()

    names = Macaw.State.standard() ++ Macaw.State.preferences()
    assert Surface.legal(v, env, names: names) == {:ok, %{}}
    assert fetched() == []

    assert Surface.legal(v, env, names: ["window", "host"]) ==
             {:ok, %{"host" => MapSet.new(["api"])}}

    assert fetched() == ["services"]
  end

  # Measured 2026-11-19 with declared values (read in the caller, with no fetch), one
  # name asked: 484 reductions over 5 values_from states and 484 over 500; legal/2 spends
  # 1,542 over 5 and 133,073 over 500.
  @tag verifies: "values-from-names"
  test "legal/3 reads only the named states' sources, at a cost the surface's other states don't change" do
    defined!()
    # Fetched: each named source once, a name asked twice read once, no other.
    {v, sources} = many(50, false)
    _ = fetched()
    env = [sources: sources, now: @now]

    assert Surface.legal(v, env, names: ["s7"]) == {:ok, %{"s7" => MapSet.new(["a", "b"])}}
    assert fetched() == ["src7"]

    assert {:ok, legal} = Surface.legal(v, env, names: ["s3", "s9", "s3"])
    assert Map.keys(legal) == ["s3", "s9"]
    assert Enum.sort(fetched()) == ["src3", "src9"]

    # Counted: one name's read costs the same over 5 values_from states as over 500.
    {small, small_sources} = many(5, true)
    {large, large_sources} = many(500, true)
    small_env = [sources: small_sources, now: @now]
    large_env = [sources: large_sources, now: @now]

    assert Surface.legal(small, small_env, names: ["s2"]) ==
             Surface.legal(large, large_env, names: ["s2"])

    {few, _answer} = Work.reductions(fn -> Surface.legal(small, small_env, names: ["s2"]) end)
    {many, _answer} = Work.reductions(fn -> Surface.legal(large, large_env, names: ["s2"]) end)

    assert many <= few * 1.1 + 100,
           "one name's legal/3 cost #{many} reductions over 500 states, #{few} over 5"

    assert fetched() == []
  end
end
