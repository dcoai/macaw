defmodule Macaw.StateSnapshotTest do
  # Session persistence and state snapshots (spec/03 §3, §4, #264, #302): the session holds
  # what the URL would, out of any link; a snapshot holds what persistence holds, less
  # `snapshot: false`, with no identity, and restores value by value as untrusted input.
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Macaw.{Registry, State, Surface}
  alias Macaw.Layers.Color
  alias Macaw.State.Persistence.Session
  alias Macaw.State.Snapshot
  alias Macaw.Test.Rows

  @registry Registry.new!([Macaw.Builtin, Macaw.Test.StatePackage])
  @params %{"agg" => %{type: :category, values: ["max", "mean"], default: "mean"}}

  @declared %{
    "level" => %{type: :number},
    "at" => %{type: :time},
    "where" => %{type: :point},
    "tint" => %{type: :color},
    "note" => %{type: :text},
    "agg" => %{type: :category, values: ["max", "mean"], initial: "mean"},
    "search" => %{type: :text, persist: false},
    "draft" => %{type: :text, snapshot: false},
    "viewer" => %{type: :text, initial: {:host, "viewer"}}
  }

  defp state(opts \\ []) do
    surface =
      Surface.build!("status",
        state: Keyword.get(opts, :state, @declared),
        cells: [
          {"macaw.table",
           source: "services", settings: %{"identity" => "t"}, params: %{"agg" => {:state, "agg"}}},
          {"test.brush", []}
        ]
      )

    sources = %{"services" => {%Rows{params: @params}, nil}}
    {:ok, validated} = Surface.validate(surface, @registry, sources)
    host = Keyword.get(opts, :host, %{"viewer" => "ann"})
    {:ok, state} = State.new(validated, host: host)
    state
  end

  defp put(state, values), do: %{state | values: Map.merge(state.values, values)}

  defp changed do
    put(state(), %{
      "level" => 3,
      "at" => ~U[2026-11-11 10:00:00.250Z],
      "where" => {-122.5, 37.75},
      "tint" => Color.parse!("#3b6fa8"),
      "note" => "a & b",
      "agg" => "max",
      "search" => "my secret",
      "draft" => "half a thought",
      "selection" => %{"t" => ~U[2026-11-11 09:00:00.000000Z]},
      "window" => %{last: 300}
    })
  end

  @tag verifies: "state-persist-session"
  test "every type round-trips through a session map, under the surface's name, out of the URL" do
    s = changed()
    session = State.persist(s, Session, %{"user_token" => "t"})

    # The session's other keys are kept, and only what changed is written, as text.
    assert session["user_token"] == "t"

    assert session["status"] == %{
             "agg" => "max",
             "at" => "2026-11-11T10:00:00.250Z",
             "draft" => "half a thought",
             "level" => "3",
             "note" => "a & b",
             "selection" => %{"t" => "2026-11-11T09:00:00.000000Z"},
             "tint" => "#3b6fa8",
             "where" => "-122.5,37.75",
             "window" => %{"last" => "300"}
           }

    assert {:ok, restored, []} = State.restore(state(), Session, session)
    assert restored.values == Map.put(s.values, "search", nil)

    # A store with nothing to write removes the surface's key; what loads that isn't a map
    # restores nothing, and a carrier that isn't a map loads nothing.
    assert State.persist(state(), Session, session) == %{"user_token" => "t"}
    fresh = state()

    assert State.restore(fresh, Session, %{"status" => "x"}) ==
             {:ok, fresh, [{[:state], {:type, :map}}]}

    assert State.restore(fresh, Session, nil) == {:ok, fresh, []}
  end

  @tag verifies: "state-snapshot"
  test "a snapshot holds what persistence holds, less snapshot: false, and no identity" do
    snapshot = State.snapshot(changed())
    assert %Snapshot{surface: "status"} = snapshot
    names = Enum.map(snapshot.states, & &1.state)

    # persist: false and snapshot: false are left out; values at their initial (the host's
    # viewer) aren't written; every other value is its text, in name order.
    assert names == ~w(agg at level note selection tint where window)
    refute "search" in names
    refute "draft" in names
    refute "viewer" in names
    assert %{state: "where", value: "-122.5,37.75"} in snapshot.states

    # It holds no identity: the struct is the surface and its states, each a state and its
    # value, and no value is the viewer's.
    assert snapshot |> Map.from_struct() |> Map.keys() |> Enum.sort() == [:states, :surface]
    assert Enum.all?(snapshot.states, &(Map.keys(&1) |> Enum.sort() == [:state, :value]))
    refute inspect(snapshot) =~ "ann"

    # A theme color has no text form, so it isn't held.
    themed = put(state(), %{"tint" => {:color, "accent"}, "note" => "x"})
    assert State.snapshot(themed).states == [%{state: "note", value: "x"}]
  end

  @tag verifies: "state-snapshot"
  test "a snapshot restores for a different viewer, who keeps their own identity" do
    snapshot = State.snapshot(changed())

    # Bob restores Ann's snapshot: her view comes back, his host-given values stay his.
    bob = state(host: %{"viewer" => "bob"})
    assert {:ok, restored, []} = State.restore_snapshot(bob, snapshot)
    assert State.get(restored, "viewer") == {:ok, "bob"}
    assert State.get(restored, "agg") == {:ok, "max"}
    assert State.get(restored, "at") == {:ok, ~U[2026-11-11 10:00:00.250Z]}
    assert State.get(restored, "window") == {:ok, %{last: 300}}

    # What a snapshot leaves out keeps the restorer's value.
    assert State.get(restored, "draft") == {:ok, nil}
    assert State.get(restored, "search") == {:ok, nil}

    # Every value it holds is back as the term it was.
    for %{state: name} <- snapshot.states,
        do: assert(State.get(restored, name) == State.get(changed(), name))
  end

  @tag verifies: "state-snapshot-restore"
  test "a value the current schema refuses is dropped by path, the rest restored" do
    # A snapshot saved under an older schema: agg allowed "sum" then, level was text, a
    # source has gone, and draft has since been declared snapshot: false.
    old = %Snapshot{
      surface: "status",
      states: [
        %{state: "agg", value: "sum"},
        %{state: "level", value: "three"},
        %{state: "gone", value: "x"},
        %{state: "draft", value: "kept back"},
        %{state: "search", value: "secret"},
        %{state: "note", value: "kept"},
        {"not", "an entry"},
        %{state: 7, value: "x"}
      ]
    }

    assert {:ok, r, dropped} = State.restore_snapshot(state(), old)
    assert State.get(r, "note") == {:ok, "kept"}

    assert dropped == [
             {[:state, "agg"], {:not_allowed, "sum"}},
             {[:state, "level"], {:type, :number}},
             {[:state, "gone"], {:unknown_state, "gone"}},
             {[:state, "draft"], :not_snapshotted},
             {[:state, "search"], :not_snapshotted},
             {[:snapshot, :states, 6], {:type, :entry}},
             {[:state, 7], {:unknown_state, 7}}
           ]

    # Everything dropped keeps the restorer's value.
    assert State.get(r, "agg") == {:ok, "mean"}
    assert State.get(r, "draft") == {:ok, nil}

    # A value a bound request param refuses: dropped at the param's path.
    bound = state(state: Map.put(@declared, "agg", %{type: :category, initial: "mean"}))

    assert {:ok, _r, [{[:cells, "table_services", :params, "agg"], {:enum, ["max", "mean"]}}]} =
             State.restore_snapshot(bound, %Snapshot{
               surface: "status",
               states: [%{state: "agg", value: "sum"}]
             })

    # A snapshot of another surface, one whose states aren't a list, or what isn't a
    # snapshot restores nothing.
    s = state()
    other = %Snapshot{surface: "other", states: [%{state: "note", value: "x"}]}

    assert State.restore_snapshot(s, other) ==
             {:ok, s, [{[:snapshot, :surface], {:surface_mismatch, "other"}}]}

    assert State.restore_snapshot(s, %Snapshot{surface: "status", states: %{}}) ==
             {:ok, s, [{[:snapshot, :states], {:type, :list}}]}

    assert State.restore_snapshot(s, %{states: []}) ==
             {:ok, s, [{[:snapshot], {:type, :snapshot}}]}
  end

  @tag verifies: "state-snapshot"
  test "snapshot: false round-trips through the surface's forms, written only when false" do
    {:ok, surface} =
      Surface.new(
        name: "s",
        cells: %{"b" => %{component: "test.brush", place: %{x: 0, y: 0, w: 1, h: 1}}},
        state: %{"d" => %{type: :text, snapshot: false}, "n" => %{type: :number}}
      )

    assert Surface.to_map(surface).surface.state == %{
             "d" => %{type: :text, snapshot: false},
             "n" => %{type: :number}
           }

    {:ok, json} = Surface.to_json(surface)
    assert Surface.from_json(json) == {:ok, surface}

    assert {:error, [{[:state, "d", :snapshot], {:type, :boolean}}]} =
             Surface.new(
               name: "s",
               cells: %{"b" => %{component: "test.brush", place: %{x: 0, y: 0, w: 1, h: 1}}},
               state: %{"d" => %{type: :text, snapshot: "no"}}
             )
  end

  @tag verifies: "state-snapshot-restore"
  property "restoring a generated snapshot never raises, and keeps only legal values" do
    s = state()
    names = Map.keys(s.values) ++ ["nope", ""]

    text =
      one_of([
        string(:printable, max_length: 12),
        constant("3"),
        constant("2026-11-11T10:00:00Z"),
        constant("max")
      ])

    value =
      one_of([
        text,
        map(list_of(tuple({one_of([text, constant("last")]), text}), max_length: 3), &Map.new/1),
        integer(),
        constant(nil)
      ])

    entry =
      one_of([
        map(tuple({member_of(names), value}), fn {n, v} -> %{state: n, value: v} end),
        constant({"junk"}),
        constant(%{state: "note"})
      ])

    check all(states <- list_of(entry, max_length: 8)) do
      assert {:ok, r, dropped} =
               State.restore_snapshot(s, %Snapshot{surface: "status", states: states})

      assert is_list(dropped)

      for {name, value} <- r.values, value != s.values[name] do
        assert Macaw.State.Apply.judge(s, name, value) == {:ok, value}
      end
    end
  end
end
