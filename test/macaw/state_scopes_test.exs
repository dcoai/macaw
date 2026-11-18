defmodule Macaw.StateScopesTest do
  # The scopes past :surface as far as a live runtime needs them (spec/03 §1.5, §1.6, §2.1):
  # a :shared state's owner and its mirrors, apply/3 with scopes:, put/2, and the instance a
  # wire payload names.
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Macaw.{Registry, State, Surface}
  alias Macaw.Data.Event
  alias Macaw.State.Source
  alias Macaw.Test.Rows

  @now ~U[2026-11-10 12:00:00Z]
  @registry Registry.new!([Macaw.Builtin])
  @params %{"agg" => %{type: :category, values: ["max", "mean"], default: "mean"}}

  @state %{
    "pick" => %{type: :text, scope: :shared},
    "agg" => %{type: :category, values: ["max", "mean", "sum"], initial: "max", scope: :shared},
    "order" => %{type: :category, values: ["asc", "desc"], initial: "asc"}
  }

  @actions [
    %{on: "sort", set: "pick", value: {:event, [:value, "sort"]}},
    %{on: "sort", set: "order", value: {:event, [:value, "order"]}},
    %{on: "select", set: "agg", value: {:event, [:row, "agg"]}}
  ]

  defp state do
    {:ok, surface} =
      Surface.new(
        name: "wall",
        layout: {:stack, order: ["t"]},
        state: @state,
        cells: %{
          "t" => %{
            component: "macaw.table",
            source: "services",
            settings: %{"identity" => "host"},
            params: %{"agg" => {:state, "agg"}},
            actions: @actions
          }
        }
      )

    sources = %{"services" => {%Rows{params: @params, name: "services"}, nil}}
    {:ok, validated} = Surface.validate(surface, @registry, sources)
    {:ok, state} = State.new(validated)
    {validated, state}
  end

  defp surface do
    {validated, _state} = state()
    validated.surface
  end

  defp event(name, fields) do
    {:ok, event} =
      Event.new([name: name, instance: "wall-t", initiator: :visitor, time: @now] ++ fields)

    event
  end

  defp shared?(state, name),
    do: match?({:ok, %Source{scope: :shared}}, Map.fetch(state.declared, name))

  @tag verifies: "state-apply-scopes"
  test "apply/3 applies an event's writes to the named scopes only, and a :shared source round-trips" do
    {_v, s} = state()

    # A source declares :shared; it round-trips through the map and JSON forms.
    assert {:ok, %Source{scope: :shared}} = Source.new(%{type: :text, scope: :shared})
    surface = surface()
    assert Surface.to_map(surface).surface.state["pick"] == %{type: :text, scope: :shared}
    {:ok, json} = Surface.to_json(surface)
    assert Surface.from_json(json) == {:ok, surface}
    assert Surface.from_map(Surface.to_map(surface)) == {:ok, surface}

    # The owner applies the :shared writes, a viewer the others; selection is :surface.
    sort = event("sort", value: %{"sort" => "v", "order" => "desc"})
    assert {:ok, owner, ["pick"]} = State.apply(s, sort, scopes: [:shared])
    assert {:ok, viewer, ["order"]} = State.apply(s, sort, scopes: [:surface])
    assert State.get(owner, "order") == {:ok, "asc"}
    assert State.get(viewer, "pick") == {:ok, nil}

    pick = event("select", identity: %{"host" => "a"}, row: %{"agg" => "mean"})
    assert {:ok, _owner, ["agg"]} = State.apply(s, pick, scopes: [:shared])
    assert {:ok, _viewer, ["selection"]} = State.apply(s, pick, scopes: [:surface])

    # apply/2 is apply/3 with every scope, and the two scoped applies in turn give it.
    assert State.apply(s, sort) == State.apply(s, sort, scopes: [:surface, :shared])
    assert State.apply(s, sort) == State.apply(s, sort, [])
    {:ok, both, _} = State.apply(viewer, sort, scopes: [:shared])
    assert {:ok, ^both, ["order", "pick"]} = State.apply(s, sort)

    # No scope named applies nothing, and the cell and the event's name are still judged.
    assert State.apply(s, sort, scopes: []) == {:ok, s, []}

    assert State.apply(s, %{sort | instance: "wall-x"}, scopes: []) ==
             {:error, [{[:instance], {:unknown_instance, "wall-x"}}]}

    # A write to a scope not named is neither judged nor applied.
    bad = event("sort", value: %{"sort" => 7, "order" => "desc"})
    assert {:ok, _viewer, ["order"]} = State.apply(s, bad, scopes: [:surface])

    assert State.apply(s, bad, scopes: [:shared]) ==
             {:error, [{[:state, "pick"], {:type, :text}}]}

    assert State.apply(s, bad) == {:error, [{[:state, "pick"], {:type, :text}}]}

    # A bound request param the source refuses is judged at the owner.
    refused = event("select", identity: %{"host" => "a"}, row: %{"agg" => "sum"})
    assert {:ok, _viewer, ["selection"]} = State.apply(s, refused, scopes: [:surface])

    assert State.apply(s, refused, scopes: [:shared]) ==
             {:error, [{[:cells, "t", :params, "agg"], {:enum, ["max", "mean"]}}]}

    # Bad opts are faults, and nothing is applied.
    assert State.apply(s, sort, :shared) == {:error, [{[], {:type, :keyword}}]}
    assert State.apply(s, sort, [:shared]) == {:error, [{[], {:type, :keyword}}]}
    assert State.apply(s, sort, scopes: :shared) == {:error, [{[:scopes], {:type, :list}}]}

    assert State.apply(s, sort, scopes: [:shared, :local], at: 1) ==
             {:error, [{[:at], :unknown_key}, {[:scopes, 1], {:enum, State.held_scopes()}}]}
  end

  @tag verifies: "state-apply-scopes"
  property "apply/3 answers a value over generated events and opts, changing only named scopes" do
    {_v, s} = state()
    scope = one_of([member_of([:surface, :shared, :session, :local]), term()])

    check all(
            sort <- one_of([string(:printable, max_length: 4), integer(), constant(nil)]),
            order <- one_of([member_of(["asc", "desc", "up"]), integer()]),
            agg <- member_of(["max", "mean", "sum", 3, nil]),
            name <- member_of(["sort", "select", "drag"]),
            opts <-
              one_of([
                list_of(scope, max_length: 3) |> map(&[scopes: &1]),
                term(),
                constant([])
              ])
          ) do
      e =
        event(name,
          value: %{"sort" => sort, "order" => order},
          identity: if(name == "select", do: %{"host" => "a"}),
          row: %{"agg" => agg}
        )

      case State.apply(s, e, opts) do
        {:ok, next, changed} ->
          scopes = Keyword.get(opts, :scopes, State.held_scopes())

          for name <- changed,
              do: assert(if(shared?(s, name), do: :shared, else: :surface) in scopes)

          for {name, value} <- State.values(next),
              name not in changed,
              do: assert(State.get(s, name) == {:ok, value})

        {:error, [_ | _]} ->
          :ok
      end
    end
  end

  @tag verifies: "state-put"
  test "put/2 puts an owner's values, dropping by path each one it can't use" do
    {_v, s} = state()

    # An owner and a viewer's mirror: the viewer applies its own scopes, the owner the
    # :shared ones, and the mirror puts what the owner changed; the viewer then holds what
    # apply/2 gives.
    sort = event("sort", value: %{"sort" => "v", "order" => "desc"})
    {:ok, owner, changed} = State.apply(s, sort, scopes: [:shared])
    {:ok, viewer, ["order"]} = State.apply(s, sort, scopes: [:surface])
    published = Map.take(State.values(owner), changed)
    assert {:ok, mirrored, ["pick"], []} = State.put(viewer, published)
    {:ok, applied, _} = State.apply(s, sort)
    assert mirrored == applied

    # A mirror rejoining takes the owner's values whole; equal values change nothing.
    shared =
      for {name, value} <- State.values(owner), shared?(s, name), into: %{}, do: {name, value}

    assert {:ok, ^mirrored, [], []} = State.put(mirrored, shared)

    # Each value judged as restore/3 judges it, already a term: an unknown name, a value of
    # the wrong type or outside its values, and one a bound param refuses are dropped by
    # path; the rest are put, in name order.
    given = %{
      "nope" => 1,
      "order" => "up",
      "pick" => 7,
      "agg" => "sum",
      "selection" => %{"host" => "b"},
      "window" => %{last: 60}
    }

    assert {:ok, put, ["selection", "window"], dropped} = State.put(s, given)

    assert dropped == [
             {[:cells, "t", :params, "agg"], {:enum, ["max", "mean"]}},
             {[:state, "nope"], {:unknown_state, "nope"}},
             {[:state, "order"], {:not_allowed, "up"}},
             {[:state, "pick"], {:type, :text}}
           ]

    assert State.get(put, "agg") == {:ok, "max"}
    assert State.get(put, "window") == {:ok, %{last: 60}}

    assert {:ok, _, [], [{[:state, "window"], {:type, :window}}]} =
             State.put(s, %{"window" => %{last: -1}})

    # A category given as an atom is read as its spelling, and no atom is made.
    assert {:ok, _, ["agg"], []} = State.put(s, %{"agg" => :mean})

    # What isn't a map puts nothing.
    assert State.put(s, [{"pick", "v"}]) == {:ok, s, [], [{[:state], {:type, :map}}]}
    assert State.put(s, nil) == {:ok, s, [], [{[:state], {:type, :map}}]}
  end

  @tag verifies: "state-put"
  property "put/2 never raises over generated values, and keeps only values apply/2 accepts" do
    {_v, s} = state()
    names = member_of(["pick", "agg", "order", "selection", "window", "nope"])
    value = one_of([member_of(["v", "max", "mean", "sum", "asc", "desc", :mean]), term()])

    check all(
            given <-
              one_of([map(list_of(tuple({names, value}), max_length: 6), &Map.new/1), term()])
          ) do
      assert {:ok, put, changed, dropped} = State.put(s, given)
      assert changed == Enum.sort(changed)
      assert is_list(dropped)

      for name <- changed do
        {:ok, value} = State.get(put, name)

        # A standard value is judged by apply/2's own rule: the same value put alone is put.
        case Map.fetch(put.declared, name) do
          {:ok, source} -> assert Source.judge(source, value) == {:ok, value}
          :error -> assert {:ok, _, [^name], []} = State.put(s, %{name => value})
        end
      end

      # Every value put is one the bound param accepts.
      assert State.get(put, "agg") in [{:ok, "max"}, {:ok, "mean"}, {:ok, nil}]
    end
  end

  @tag verifies: "state-instance"
  test "instance/1 reads the instance a payload names, or :error, never a raise" do
    {v, _s} = state()
    payload = ~s({"instance": "wall-t", "name": "sort", "value": {"sort": "v", "order": "asc"}})

    assert State.instance(%{"mw" => payload}) == {:ok, "wall-t"}
    {:ok, event} = State.event(v, %{"mw" => payload}, @now)
    assert event.instance == "wall-t"

    # An instance no surface holds is still named: whether it is a cell is event/3's.
    assert State.instance(%{"mw" => ~s({"instance": "other-x"})}) == {:ok, "other-x"}

    for params <- [
          nil,
          "mw",
          %{},
          %{"mw" => 7},
          %{"mw" => "not json"},
          %{"mw" => "[1, 2]"},
          %{"mw" => ~s({"name": "sort"})},
          %{"mw" => ~s({"instance": 7})},
          %{"mw" => ~s({"instance": null})},
          %{"mw" => ~s({"instance": "wall-t", "pad": ") <> String.duplicate("x", 8192) <> ~s("})}
        ] do
      assert State.instance(params) == :error
    end
  end

  @tag verifies: "state-instance"
  property "instance/1 answers a value over generated payloads, the instance event/3 reads" do
    {v, _s} = state()

    check all(
            instance <- one_of([constant("wall-t"), string(:printable, max_length: 8), term()]),
            name <- one_of([constant("sort"), term()]),
            text <- string(:printable, max_length: 20),
            raw? <- boolean()
          ) do
      mw =
        if raw?,
          do: text,
          else: JSON.encode!(%{"instance" => jsonable(instance), "name" => jsonable(name)})

      case State.instance(%{"mw" => mw}) do
        {:ok, named} ->
          assert is_binary(named)

          with {:ok, event} <- State.event(v, %{"mw" => mw}, @now),
               do: assert(event.instance == named)

        :error ->
          assert match?({:error, _}, State.event(v, %{"mw" => mw}, @now))
      end
    end
  end

  @tag verifies: "state-read"
  property "read/1 routes as instance/1 does, and event/3 of the read answers as of the params" do
    {v, _s} = state()

    check all(
            instance <- one_of([constant("wall-t"), string(:printable, max_length: 8), term()]),
            name <- one_of([constant("sort"), constant("select"), term()]),
            value <-
              one_of([
                constant(%{"sort" => "v", "order" => "asc"}),
                constant(%{"sort" => 7}),
                constant(nil),
                integer(),
                string(:printable, max_length: 5)
              ]),
            text <- string(:printable, max_length: 20),
            raw? <- boolean()
          ) do
      mw =
        if raw?,
          do: text,
          else:
            JSON.encode!(%{
              "instance" => jsonable(instance),
              "name" => jsonable(name),
              "value" => value
            })

      params = %{"mw" => mw}

      case State.read(params) do
        {:ok, named, read} ->
          assert State.instance(params) == {:ok, named}
          assert State.event(v, read, @now) == State.event(v, params, @now)

        :error ->
          assert State.instance(params) == :error
      end
    end

    long = ~s({"instance": "wall-t", "pad": ") <> String.duplicate("x", 8192) <> ~s("})

    for params <- [nil, %{}, %{"mw" => 7}, %{"mw" => "[1]"}, %{"mw" => long}],
        do: assert(State.read(params) == :error)
  end

  # The calls to `JSON.decode/1` this process makes while `fun` runs: a trace session of its
  # own traces this process alone, and a counter, its tracer, counts the call messages once
  # every one is delivered.
  defp decodes(fun) do
    me = self()
    counter = spawn_link(fn -> count_decodes(me, 0) end)
    session = :trace.session_create(:state_read_decodes, counter, [])
    # A pattern covers loaded modules only.
    Code.ensure_loaded!(JSON)
    1 = :trace.function(session, {JSON, :decode, 1}, true, [:local])
    :trace.process(session, me, true, [:call])
    result = fun.()
    :trace.process(session, me, false, [:call])
    ref = :trace.delivered(session, me)
    receive do: ({:trace_delivered, ^me, ^ref} -> :ok)
    send(counter, {:count, me})
    count = receive do: ({:decodes, n} -> n)
    true = :trace.session_destroy(session)
    {result, count}
  end

  defp count_decodes(me, n) do
    receive do
      {:trace, ^me, :call, {JSON, :decode, [_text]}} -> count_decodes(me, n + 1)
      {:count, ^me} -> send(me, {:decodes, n})
    end
  end

  @tag verifies: "state-read"
  test "routing and reading an event through read/1 decodes its JSON once" do
    {v, _s} = state()
    payload = ~s({"instance": "wall-t", "name": "sort", "value": {"sort": "v", "order": "asc"}})
    params = %{"mw" => payload}

    {once, reads} =
      decodes(fn ->
        {:ok, "wall-t", read} = State.read(params)
        State.event(v, read, @now)
      end)

    {twice, both} =
      decodes(fn ->
        {:ok, "wall-t"} = State.instance(params)
        State.event(v, params, @now)
      end)

    assert {:ok, %{instance: "wall-t"}} = once
    assert once == twice
    assert reads == 1, "routing and reading one event decoded its JSON #{reads} times"
    assert both == 2
  end

  defp jsonable(term) when is_binary(term),
    do: if(String.valid?(term), do: term, else: inspect(term))

  defp jsonable(term) when is_number(term) or is_boolean(term) or is_nil(term),
    do: term

  defp jsonable(term), do: inspect(term)
end
