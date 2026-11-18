defmodule Macaw.LegalSetTest do
  # The request-time check of a state's write (spec/07 §2.2, #413): legal/2 answers each
  # state's legal values as a set, spelled once, so an event's check costs its written
  # values, never the legal ones. Not async: a count of reductions wants no other test
  # loading code.
  use ExUnit.Case, async: false

  alias Macaw.{State, Surface}
  alias Macaw.Data.Event
  alias Macaw.Test.Work

  @now ~U[2026-11-18 12:05:00Z]

  defp rows(n),
    do: for(i <- 1..n, do: %{"t" => @now, "v" => i, "host" => "h#{i}"})

  defp sources(n), do: %{"services" => {%Macaw.Test.Rows{rows: rows(n)}, nil}}

  # A surface whose table's sort event sets `host`, its legal values `n` hosts, as
  # legal/2 reads them, and the state.
  defp checked(n, entry) do
    surface =
      Surface.build!("status",
        state: %{"host" => entry},
        cells: [
          {"macaw.table",
           name: "services",
           source: "services",
           actions: [%{on: "sort", set: "host", value: {:event, :value}}]}
        ]
      )

    {:ok, validated} = Surface.validate(surface, Macaw.Registry.new!([Macaw.Builtin]), sources(n))
    {:ok, legal} = Surface.legal(validated, sources: sources(n), now: @now)
    {:ok, state} = State.new(validated)
    {state, legal}
  end

  defp event(value) do
    {:ok, event} =
      Event.new(
        name: "sort",
        instance: "status-services",
        value: value,
        initiator: :visitor,
        time: @now
      )

    event
  end

  # Measured 2026-11-18 for the single state: 859 reductions against 10 legal values and
  # 40,819 against 10,000 re-spelling them on every event; 833 against either
  # testing membership.
  @tag verifies: "values-from-set"
  test "one event's legal check costs the same against 10 legal values as against 10,000" do
    for {entry, value} <- [
          {%{type: :category, values_from: "services.host"}, "h7"},
          {%{type: :category, values_from: "services.host", multi: true}, ["h7", "h3"]}
        ] do
      {small, small_legal} = checked(10, entry)
      {large, large_legal} = checked(10_000, entry)

      assert {:ok, _next, ["host"]} = State.apply(small, event(value), legal: small_legal)
      assert {:ok, _next, ["host"]} = State.apply(large, event(value), legal: large_legal)

      {few, _answer} =
        Work.reductions(fn -> State.apply(small, event(value), legal: small_legal) end)

      {many, _answer} =
        Work.reductions(fn -> State.apply(large, event(value), legal: large_legal) end)

      assert many <= few * 1.1 + 100,
             "an event cost #{many} reductions against 10,000 legal values, #{few} against 10"

      assert MapSet.size(large_legal["host"]) == 10_000
    end
  end
end
