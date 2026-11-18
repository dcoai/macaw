defmodule Macaw.StateHeldScopesTest do
  # The seven scopes (spec/03 §2.1): each declared, identified as {scope, instance, name},
  # applied, put, persisted, restored and affected across the scopes a server holds, and
  # :local declared but never held.
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Macaw.{Registry, State, Surface}
  alias Macaw.Data.Event
  alias Macaw.State.{Persistence, Source}
  alias Macaw.Test.Rows

  @now ~U[2026-11-18 12:00:00Z]
  @registry Registry.new!([Macaw.Builtin])
  @params %{"agg" => %{type: :category, values: ["max", "mean"], default: "mean"}}

  # One held source per held scope, one bound into a request param, and a :local one.
  @state %{
    "sort" => %{type: :text},
    "filter" => %{type: :category, values: ["a", "b"], initial: "a", scope: :page},
    "agg" => %{type: :category, values: ["max", "mean"], initial: "max", scope: :page},
    "scroll" => %{type: :number, scope: :region},
    "menu" => %{type: :text, scope: :session},
    "measures" => %{type: :category, values: ["metric", "imperial"], scope: :viewer},
    "pick" => %{type: :text, scope: :shared},
    "hover" => %{type: :time, scope: :local, initial: {:host, "hover"}}
  }

  @held ~w(sort filter scroll menu measures pick)
  @scope_of %{
    "sort" => :surface,
    "filter" => :page,
    "agg" => :page,
    "scroll" => :region,
    "menu" => :session,
    "measures" => :viewer,
    "pick" => :shared
  }

  @instances %{page: "/p/exio", region: "sidebar", session: "visit-1", viewer: "viewer-7"}

  defp actions,
    do: for(name <- @held, do: %{on: "sort", set: name, value: {:event, [:value, name]}})

  defp surface(name \\ "status", state \\ @state) do
    {:ok, surface} =
      Surface.new(
        name: name,
        layout: {:stack, order: ["t"]},
        state: state,
        cells: %{
          "t" => %{
            component: "macaw.table",
            source: "services",
            settings: %{"identity" => "host"},
            params: %{"agg" => {:state, "agg"}},
            actions: actions()
          }
        }
      )

    surface
  end

  defp state(opts \\ [instances: @instances], name \\ "status", declared \\ @state) do
    sources = %{"services" => {%Rows{params: @params, name: "services"}, nil}}
    {:ok, validated} = Surface.validate(surface(name, declared), @registry, sources)
    {:ok, state} = State.new(validated, opts)
    state
  end

  defp event(value, instance \\ "status-t") do
    {:ok, event} =
      Event.new(name: "sort", instance: instance, value: value, initiator: :visitor, time: @now)

    event
  end

  @tag verifies: "state-scopes-declare"
  test "a source declares each of the seven scopes, round-trips, and another scope is refused" do
    assert State.scopes() == [:local, :surface, :page, :region, :session, :viewer, :shared]
    assert State.held_scopes() == State.scopes() -- [:local]

    for scope <- State.scopes() do
      assert {:ok, %Source{scope: ^scope}} = Source.new(%{type: :text, scope: scope})
    end

    surface = surface()
    assert Surface.from_map(Surface.to_map(surface)) == {:ok, surface}
    {:ok, json} = Surface.to_json(surface)
    assert json =~ ~s({"$atom":"session"})
    assert Surface.from_json(json) == {:ok, surface}

    for scope <- State.scopes() -- [:surface] do
      assert Surface.to_map(surface).surface.state
             |> Enum.any?(&match?({_, %{scope: ^scope}}, &1))
    end

    assert {:error, faults} =
             Surface.new(
               name: "status",
               layout: {:stack, order: ["t"]},
               cells: %{"t" => %{component: "macaw.table", source: "services"}},
               state: %{
                 "x" => %{type: :text, scope: :global},
                 "y" => %{type: :text, scope: "page"}
               }
             )

    assert faults == [
             {[:state, "x", :scope], {:enum, State.scopes()}},
             {[:state, "y", :scope], {:enum, State.scopes()}}
           ]
  end

  @tag verifies: "state-scopes-identity"
  test "each state is identified as {scope, instance, name}; two scopes with one name are two values" do
    s = state()

    assert State.identity(s, "sort") == {:ok, {:surface, "status", "sort"}}
    assert State.identity(s, "filter") == {:ok, {:page, "/p/exio", "filter"}}
    assert State.identity(s, "scroll") == {:ok, {:region, "sidebar", "scroll"}}
    assert State.identity(s, "menu") == {:ok, {:session, "visit-1", "menu"}}
    assert State.identity(s, "measures") == {:ok, {:viewer, "viewer-7", "measures"}}
    assert State.identity(s, "pick") == {:ok, {:shared, "status", "pick"}}
    assert State.identity(s, "selection") == {:ok, {:surface, "status", "selection"}}
    assert State.identity(s, "nope") == :error

    # An instance not given is nil; the state is still held.
    bare = state([])
    assert State.identity(bare, "menu") == {:ok, {:session, nil, "menu"}}
    assert State.get(bare, "menu") == {:ok, nil}

    # Two scopes with one name: a :page "filter" on one surface and a :surface "filter" on
    # another are two identities, and a write to one leaves the other.
    other = state([instances: @instances], "other", Map.put(@state, "filter", %{type: :text}))
    assert State.identity(other, "filter") == {:ok, {:surface, "other", "filter"}}
    assert State.identity(other, "filter") != State.identity(s, "filter")

    {:ok, s2, ["filter"]} = State.apply(s, event(%{"filter" => "b"}))
    assert State.get(s2, "filter") == {:ok, "b"}
    assert State.get(other, "filter") == {:ok, nil}

    # Two sessions with one name are two identities too.
    visit2 = state(instances: %{@instances | session: "visit-2"})
    assert State.identity(visit2, "menu") != State.identity(s, "menu")

    # Two surfaces declaring "filter" at :page in one page hold one identity.
    twin = state([instances: @instances], "twin")
    assert State.identity(twin, "filter") == State.identity(s, "filter")

    # Bad instances are faults by key, every one at once.
    {:ok, validated} =
      Surface.validate(surface(), @registry, %{"services" => {%Rows{params: @params}, nil}})

    assert State.new(validated, instances: [page: "/p"]) ==
             {:error, [{[:instances], {:type, :map}}]}

    assert State.new(validated,
             instances: %{page: "", region: "Not A Name", session: 7, viewer: nil, tenant: "x"}
           ) ==
             {:error,
              [
                {[:instances, :page], {:type, :string}},
                {[:instances, :region], {:type, :name}},
                {[:instances, :session], {:type, :string}},
                {[:instances, :tenant], :unknown_key},
                {[:instances, :viewer], {:type, :string}}
              ]}
  end

  @tag verifies: "state-scopes-held"
  test "each held scope applies, puts, persists, restores and reaches affected/2" do
    s = state()
    values = %{"sort" => "v", "filter" => "b", "scroll" => 40, "menu" => "open"}
    values = Map.merge(values, %{"measures" => "imperial", "pick" => "api"})

    base = Map.take(State.values(s), @held)

    for {name, value} <- values, scope = @scope_of[name] do
      # Applied only with its own scope named.
      e = event(Map.put(base, name, value))
      assert {:ok, applied, [^name]} = State.apply(s, e, scopes: [scope])
      assert State.get(applied, name) == {:ok, value}
      assert {:ok, ^s, []} = State.apply(s, e, scopes: State.held_scopes() -- [scope])

      # Put from its owner, as a mirror takes it.
      assert {:ok, ^applied, [^name], []} = State.put(s, %{name => value})

      # values/2 answers it under its scope only.
      assert State.values(applied, scope)[name] == value

      for other <- State.scopes() -- [scope],
          do: refute(Map.has_key?(State.values(applied, other), name))

      # Persisted and restored, under the surface's name.
      carrier = State.persist(applied, Persistence.Url, %{})
      assert Map.has_key?(carrier["status"], name)
      assert {:ok, ^applied, []} = State.restore(s, Persistence.Url, carrier)
    end

    # A :page state bound into a request param is judged and reaches affected/2.
    assert {:ok, put, ["agg"], []} = State.put(s, %{"agg" => "mean"})
    assert State.affected(put, ["agg"]) == %{fetch: [{"t", "rows"}], render: ["t"]}

    assert {:ok, _, [], [{[:state, "agg"], {:not_allowed, "sum"}}]} =
             State.put(s, %{"agg" => "sum"})

    assert State.values(s, :local) == %{}
    assert State.values(s, :page) == %{"agg" => "max", "filter" => "a"}
    assert Map.keys(State.values(s, :surface)) == ["selection", "sort", "t.first", "window"]
  end

  @tag verifies: "state-scopes-held"
  property "processes splitting the held scopes, each putting the others' changes, hold apply/2's state" do
    s = state()

    value =
      one_of([member_of(["a", "b", "x", "metric", "imperial", "max", "mean"]), integer(0..9)])

    check all(
            given <- list_of(tuple({member_of(@held ++ ["agg"]), value}), max_length: 7),
            split <- list_of(member_of(State.held_scopes()), max_length: 6)
          ) do
      e = event(Map.new(given))
      mine = Enum.uniq(split)
      theirs = State.held_scopes() -- mine

      case State.apply(s, e) do
        {:ok, whole, _changed} ->
          {:ok, own, own_changed} = State.apply(s, e, scopes: mine)
          {:ok, owner, owner_changed} = State.apply(s, e, scopes: theirs)

          for name <- own_changed, do: assert(scope_of(s, name) in mine)
          for name <- owner_changed, do: assert(scope_of(s, name) in theirs)

          published = Map.take(State.values(owner), owner_changed)
          assert {:ok, mirrored, _changed, []} = State.put(own, published)
          assert mirrored == whole

        {:error, [_ | _]} ->
          :ok
      end
    end
  end

  defp scope_of(state, name) do
    {:ok, {scope, _instance, ^name}} = State.identity(state, name)
    scope
  end

  @tag verifies: "state-scopes-local"
  test "a :local source is declared and round-trips but is never held on the server" do
    s = state()
    surface = surface()

    assert surface.state["hover"].scope == :local
    assert Surface.from_map(Surface.to_map(surface)) == {:ok, surface}
    {:ok, json} = Surface.to_json(surface)
    assert Surface.from_json(json) == {:ok, surface}

    # Never held: no value, no host value asked (new/2 gave none for "hover").
    refute Map.has_key?(State.values(s), "hover")
    assert State.get(s, "hover") == :error
    assert State.identity(s, "hover") == {:ok, {:local, nil, "hover"}}
    for scope <- State.scopes(), do: refute(Map.has_key?(State.values(s, scope), "hover"))

    # Nothing on the server reads or writes it: each binding and a set are faults.
    bad = %{
      "t" => %{
        component: "macaw.table",
        source: "services",
        settings: %{"sort" => {:state, "label"}},
        params: %{"agg" => {:state, "level"}},
        actions: [%{on: "sort", set: "label", value: {:event, :value}}]
      },
      "c" => %{component: "test.counter", slots: %{"rows" => %{source: {:state, "label"}}}}
    }

    local = %{
      "label" => %{type: :text, scope: :local},
      "level" => %{type: :category, values: ["max", "mean"], scope: :local}
    }

    {:ok, bad_surface} =
      Surface.new(name: "status", layout: {:stack, order: ["c", "t"]}, state: local, cells: bad)

    registry = Registry.new!([Macaw.Builtin, Macaw.Test.SurfacePackage, Macaw.Test.StatePackage])

    assert {:error, faults} =
             Surface.validate(bad_surface, registry, %{
               "services" => {%Rows{params: @params}, nil}
             })

    assert {[:cells, "t", :settings, "sort"], {:local_state, "label"}} in faults
    assert {[:cells, "t", :params, "agg"], {:local_state, "level"}} in faults
    assert {[:cells, "t", :actions, 0, :set], {:local_state, "label"}} in faults
    assert {[:cells, "c", :slots, "rows", :source], {:local_state, "label"}} in faults

    # put/2, restore/3 and restore_snapshot/2 drop it; persist/3 and snapshot/1 never write it.
    assert {:ok, ^s, [], [{[:state, "hover"], {:local_state, "hover"}}]} =
             State.put(s, %{"hover" => @now})

    carrier = %{"status" => %{"hover" => "2026-11-18T12:00:00Z"}}

    assert State.restore(s, Persistence.Url, carrier) ==
             {:ok, s, [{[:state, "hover"], {:local_state, "hover"}}]}

    snapshot = %{State.snapshot(s) | states: [%{state: "hover", value: "2026-11-18T12:00:00Z"}]}

    assert State.restore_snapshot(s, snapshot) ==
             {:ok, s, [{[:state, "hover"], {:local_state, "hover"}}]}

    {:ok, changed, _} = State.apply(s, event(%{"sort" => "v"}))
    refute Map.has_key?(State.persist(changed, Persistence.Url, %{})["status"], "hover")
    refute Enum.any?(State.snapshot(changed).states, &(&1.state == "hover"))

    # :local is no scope apply/3 names.
    assert State.apply(s, event(%{"sort" => "v"}), scopes: [:local]) ==
             {:error, [{[:scopes, 0], {:enum, State.held_scopes()}}]}
  end

  @tag verifies: "state-scopes-local"
  property "no :local name is ever held, over generated states and events" do
    check all(
            locals <- list_of(member_of(~w(hover band cursor)), max_length: 3),
            pairs <-
              list_of(
                tuple({member_of(@held ++ ~w(hover band cursor)), member_of(["a", "v", 3])})
              )
          ) do
      given = Map.new(pairs)
      declared = Map.merge(@state, Map.new(locals, &{&1, %{type: :text, scope: :local}}))
      s = state([instances: @instances], "status", declared)
      local = for {name, %{scope: :local}} <- declared, do: name

      next =
        case State.apply(s, event(given)) do
          {:ok, next, _} -> next
          {:error, _} -> s
        end

      {:ok, put, _, _} = State.put(next, given)
      {:ok, restored, _} = State.restore(put, Persistence.Url, %{"status" => given})

      for st <- [s, next, put, restored], name <- local do
        refute Map.has_key?(State.values(st), name)
        assert State.get(st, name) == :error
      end
    end
  end
end
