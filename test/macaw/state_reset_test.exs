defmodule Macaw.StateResetTest do
  # The `reset` action (spec/03 §1.3, #448): a page control takes the view back to where
  # the page started, through apply/2 and with no socket; Macaw.State.reset/3 is the
  # effect alone, judging initials against current data and costing the states it resets.
  # Not async: a count of reductions wants no other test loading code.
  use ExUnit.Case, async: false
  use ExUnitProperties

  alias Macaw.{Registry, State, Surface}
  alias Macaw.Data.Event
  alias Macaw.State.Persistence.Url
  alias Macaw.Test.{Rows, Work}

  @now ~U[2026-11-19 12:00:00Z]
  @registry Registry.new!([Macaw.Builtin, Macaw.Test.StatePackage])
  @rows for {host, v} <- [{"b", 1.0}, {"c", 3.0}, {"a", 2.0}],
            do: %{"t" => @now, "v" => v, "host" => host}

  @declared %{
    "filter" => %{type: :text},
    "host" => %{type: :category, values_from: "services.host", initial: "a"},
    "agg" => %{type: :category, values: ["max", "mean"], initial: "mean", scope: :page},
    "lane" => %{type: :text, scope: :region},
    "pin" => %{type: :text, scope: :viewer},
    "visit" => %{type: :text, scope: :session},
    "wall" => %{type: :text, scope: :shared},
    "hover" => %{type: :text, scope: :local}
  }

  # The states a view's reset takes back: every :surface one.
  @view ~w(bins filter host selection services.first services.order services.sort window)

  defp sources(requests \\ nil),
    do: %{"services" => {%Rows{rows: @rows, name: "services", requests: requests}, nil}}

  # A surface, built: a reset action only builds where reset is an effect.
  defp built(name, opts) do
    assert {:ok, surface} = Surface.build(name, opts)
    surface
  end

  defp surface(actions \\ [%{on: "press", reset: :view}]) do
    built("status",
      state: @declared,
      variables: %{"bins" => %{type: :number, default: 20}},
      cells: [
        {"macaw.table", name: "services", source: "services"},
        {"test.brush", name: "brush"},
        {"test.button", name: "reset", actions: actions}
      ]
    )
  end

  defp state(actions \\ [%{on: "press", reset: :view}], opts \\ []) do
    {:ok, validated} = Surface.validate(surface(actions), @registry, sources())
    {:ok, state} = State.new(validated, opts)
    state
  end

  defp event(instance, name, attrs \\ []) do
    {:ok, event} =
      Event.new([name: name, instance: instance, initiator: :visitor, time: @now] ++ attrs)

    event
  end

  defp press, do: event("status-reset", "press")

  defp sort(column, order),
    do: event("status-services", "sort", value: %{"sort" => column, "order" => order})

  defp brush(window), do: event("status-brush", "brush", value: window)

  defp apply!(state, event) do
    {:ok, state, _changed} = State.apply(state, event)
    state
  end

  defp html(safe), do: Phoenix.HTML.safe_to_string(safe)

  describe "the action" do
    @tag verifies: "state-reset-action"
    test "a reset of view, page or names builds and round-trips through the forms" do
      actions = [
        %{on: "press", reset: :view},
        %{on: :press, reset: "page"},
        %{on: "press", reset: [:filter, "theme", "window"]}
      ]

      surface = surface(actions)

      assert surface.cells["reset"].actions == [
               %{on: "press", reset: :view},
               %{on: "press", reset: :page},
               %{on: "press", reset: ["filter", "theme", "window"]}
             ]

      assert Surface.from_map(Surface.to_map(surface)) == {:ok, surface}
      assert {:ok, json} = Surface.to_json(surface)
      assert json =~ ~s("reset":["filter","theme","window"])
      assert Surface.from_json(json) == {:ok, surface}
      assert {:ok, _validated} = Surface.validate(surface, @registry, sources())
    end

    @tag verifies: "state-reset-action"
    test "every bad reset action is a fault at its path, built and validated" do
      at = [:cells, "reset", :actions]

      assert {:error, faults} =
               Surface.new(
                 name: "status",
                 layout: {:stack, order: ["reset"]},
                 cells: %{
                   "reset" => %{
                     component: "test.button",
                     actions: [
                       %{on: "press", reset: :everything},
                       %{on: "press", reset: []},
                       %{on: "press", reset: ["a", "", "a"]},
                       %{on: "press", reset: :view, set: "a", value: {:event, :value}},
                       %{on: "press", reset: :view, navigate: "home"},
                       %{reset: :view, extra: 1}
                     ]
                   }
                 }
               )

      assert faults == [
               {at ++ [0, :reset], {:type, :reset}},
               {at ++ [1, :reset], {:type, :reset}},
               {at ++ [2, :reset, 1], {:type, :name}},
               {at ++ [2, :reset, 2], {:duplicate, "a"}},
               {at ++ [3, :reset], :one_effect},
               {at ++ [4, :reset], :one_effect},
               {at ++ [5, :extra], :unknown_key},
               {at ++ [5, :on], :required}
             ]

      # At validation each name is judged against the surface's states, all at once.
      named = surface([%{on: "press", reset: ~w(nowhere hover visit wall filter theme)}])

      assert Surface.validate(named, @registry, sources()) ==
               {:error,
                [
                  {at ++ [0, :reset, 0], {:unknown_state, "nowhere"}},
                  {at ++ [0, :reset, 1], {:local_state, "hover"}},
                  {at ++ [0, :reset, 2], {:reset_scope, :session}},
                  {at ++ [0, :reset, 3], {:reset_scope, :shared}}
                ]}

      # A mirror is its export's, put by the page.
      mirrored =
        built("status",
          state: %{"seen" => %{type: :text, from: {:export, "other", "pick"}}},
          cells: [{"test.button", name: "reset", actions: [%{on: "press", reset: ["seen"]}]}]
        )

      assert Surface.validate(mirrored, @registry, sources()) ==
               {:error, [{at ++ [0, :reset, 0], {:mirrored, "seen"}}]}
    end

    @tag verifies: "state-reset-action"
    test "an own reset action on an event turns off the component's defaults on it" do
      surface =
        built("status",
          cells: [
            {"macaw.table",
             name: "services", source: "services", actions: [%{on: "sort", reset: :view}]}
          ]
        )

      {:ok, validated} = Surface.validate(surface, @registry, sources())
      # The sort defaults are off, the range's still on.
      refute Map.has_key?(validated.state, "services.sort")
      assert Map.has_key?(validated.state, "services.first")
    end
  end

  describe "reset/3" do
    @tag verifies: "state-reset-pure"
    test "a view's, a page's and named states go back, a preference only when named" do
      fresh = state([%{on: "press", reset: :view}], instances: %{viewer: "v1"})

      {:ok, moved, _changed, []} =
        State.put(fresh, %{
          "filter" => "x",
          "agg" => "max",
          "lane" => "l",
          "pin" => "p",
          "visit" => "s",
          "wall" => "w",
          "theme" => "dark",
          "bins" => 5
        })

      moved = moved |> apply!(sort("host", "desc")) |> apply!(brush(%{from: 1, to: 2}))

      assert {:ok, view, changed, []} = State.reset(moved, :view)
      assert changed == ~w(bins filter services.order services.sort window)

      for name <- @view, do: assert(State.get(view, name) == State.get(fresh, name))

      for name <- ~w(agg lane pin visit wall theme),
          do: assert(State.get(view, name) == State.get(moved, name), name)

      # A page-level reset takes the page's states back too.
      assert {:ok, page, changed, []} = State.reset(moved, :page)
      assert changed == ~w(agg bins filter services.order services.sort window)
      assert State.get(page, "agg") == {:ok, "mean"}
      assert State.get(page, "lane") == {:ok, "l"}

      # Named: a region's, a viewer's and a preference, nothing else.
      assert {:ok, named, ["lane", "pin", "theme"], []} =
               State.reset(moved, ["theme", "pin", "lane"])

      assert State.values(named) ==
               Map.merge(State.values(moved), %{"lane" => nil, "pin" => nil, "theme" => nil})

      # A reset of states already at their initial values changes nothing.
      assert {:ok, ^fresh, [], []} = State.reset(fresh, :view)
      assert State.reset(fresh, :page, []) == State.reset(fresh, :page)
    end

    @tag verifies: "state-reset-pure"
    test "session, shared, unknown, local, mirrored and repeated names, a bad target and bad opts reset nothing" do
      state = state()

      assert State.reset(state, ["visit", "wall", "nowhere", "hover", "filter", "filter", 7]) ==
               {:error,
                [
                  {[:reset, 0], {:reset_scope, :session}},
                  {[:reset, 1], {:reset_scope, :shared}},
                  {[:reset, 2], {:unknown_state, "nowhere"}},
                  {[:reset, 3], {:local_state, "hover"}},
                  {[:reset, 5], {:duplicate, "filter"}},
                  {[:reset, 6], {:unknown_state, 7}}
                ]}

      for target <- [:everything, [], "view", nil, %{}],
          do: assert(State.reset(state, target) == {:error, [{[:reset], {:type, :reset}}]})

      assert State.reset(state, :view, :legal) == {:error, [{[], {:type, :keyword}}]}

      assert State.reset(state, :view, scopes: [:surface], legal: %{"host" => 1}) ==
               {:error, [{[:legal, "host"], {:type, :list}}, {[:scopes], :unknown_key}]}
    end
  end

  # One step of a visitor's: a view change, or a change to another scope's state.
  defp step do
    one_of([
      tuple({constant(:sort), member_of(~w(t v host)), member_of(~w(asc desc))}),
      tuple({constant(:range), integer(0..40)}),
      tuple({constant(:select), member_of(~w(a b c))}),
      tuple({constant(:brush), integer(0..9), integer(10..20)}),
      tuple({constant(:put), member_of(~w(filter host bins)), member_of(~w(x a 3))}),
      tuple(
        {constant(:other), member_of(~w(agg lane pin visit wall theme)), member_of(~w(max p))}
      )
    ])
  end

  defp take(state, {:sort, column, order}), do: apply!(state, sort(column, order))

  defp take(state, {:range, first}),
    do: apply!(state, event("status-services", "range", value: %{"first" => first}))

  defp take(state, {:select, host}),
    do: apply!(state, event("status-services", "select", identity: %{"host" => host}))

  defp take(state, {:brush, from, to}), do: apply!(state, brush(%{from: from, to: to}))

  defp take(state, {:put, "bins", _value}), do: put(state, "bins", 3)
  defp take(state, {:put, name, value}), do: put(state, name, value)
  defp take(state, {:other, "agg", _value}), do: put(state, "agg", "max")
  defp take(state, {:other, name, value}), do: put(state, name, value)

  defp put(state, name, value) do
    {:ok, state, _changed, []} = State.put(state, %{name => value})
    state
  end

  @tag verifies: "state-reset-fresh"
  property "any sequence of view changes then reset: view is the fresh page, and the URL the plain page's" do
    fresh = state([%{on: "press", reset: :view}], instances: %{viewer: "v1", session: "s1"})

    check all(steps <- list_of(step(), max_length: 12)) do
      moved = Enum.reduce(steps, fresh, &take(&2, &1))
      assert {:ok, reset, _changed} = State.apply(moved, press())

      # Every view state is the fresh page's; every other state is as the visitor left it.
      others = Map.drop(State.values(moved), @view)
      assert State.values(reset) == Map.merge(State.values(fresh), others)

      {:ok, kept, _changed, []} = State.put(fresh, others)
      assert reset == kept

      assert State.persist(reset, Url, %{"page" => "2"}) ==
               State.persist(kept, Url, %{"page" => "2"})

      # With view changes alone, the reset is the fresh page and the URL the plain page's.
      unless Enum.any?(steps, &match?({:other, _, _}, &1)) do
        assert reset == fresh
        assert State.persist(reset, Url, %{"page" => "2"}) == %{"page" => "2"}
      end
    end
  end

  describe "applied live" do
    @tag verifies: "state-reset-live"
    test "a reset answers the changed names, and affected/2 their readers alone" do
      fresh = state()
      sorted = apply!(fresh, sort("host", "desc"))
      brushed = apply!(sorted, brush(%{from: 1, to: 2}))

      # Only the states the reset moves change: the filter, never touched, isn't among them.
      assert {:ok, reset, changed} = State.apply(brushed, press())
      assert changed == ["services.order", "services.sort", "window"]
      assert reset == fresh

      # The sort is read by the table's request, the window by its time field.
      assert State.affected(reset, changed) == %{
               fetch: [{"services", "rows"}],
               render: ["services"]
             }

      # A view at its starting point changes nothing, and so renders nothing.
      assert {:ok, ^fresh, []} = State.apply(fresh, press())
      assert State.affected(fresh, []) == %{fetch: [], render: []}

      # The selection alone re-renders the table, which it is handed to, and fetches nothing.
      picked = apply!(fresh, event("status-services", "select", identity: %{"host" => "a"}))
      assert {:ok, _reset, ["selection"]} = State.apply(picked, press())
      assert State.affected(picked, ["selection"]) == %{fetch: [], render: ["services"]}
    end

    @tag verifies: "state-reset-live"
    test "writes/2 lists every state a view's reset takes back, all the surface's, so nothing goes to the visit" do
      state = state([%{on: "press", reset: :view}], instances: %{session: "s1"})
      assert {:ok, writes} = State.writes(state, press())
      assert writes == for(name <- @view, do: {:surface, "status", name})

      named = state([%{on: "press", reset: ["agg", "filter"]}], instances: %{page: "/p"})

      assert State.writes(named, press()) ==
               {:ok, [{:page, "/p", "agg"}, {:surface, "status", "filter"}]}

      # In the actions' declared order, each state once.
      twice = state([%{on: "press", reset: ["window", "agg"]}, %{on: "press", reset: :view}])
      {:ok, writes} = State.writes(twice, press())
      names = for {_scope, _instance, name} <- writes, do: name
      assert names == ["window", "agg"] ++ (@view -- ["window"])

      # A process holding the surface's scope applies the view's reset, and leaves a
      # page's state to the page.
      {:ok, moved, _changed, []} = State.put(named, %{"agg" => "max", "filter" => "x"})
      assert {:ok, held, ["filter"]} = State.apply(moved, press(), scopes: [:surface])
      assert State.get(held, "agg") == {:ok, "max"}
    end

    @tag verifies: "state-reset-live"
    test "actions run in order: a later set on the same event writes over the reset" do
      actions = [
        %{on: "press", reset: :view},
        %{on: "press", set: "filter", value: {:event, :value}}
      ]

      state = state(actions)
      {:ok, moved, _changed, []} = State.put(state, %{"filter" => "x", "bins" => 3})

      assert {:ok, reset, ["bins", "filter"]} =
               State.apply(moved, event("status-reset", "press", value: "y"))

      assert State.get(reset, "filter") == {:ok, "y"} and State.get(reset, "bins") == {:ok, 20}
    end
  end

  @tag verifies: "state-reset-links"
  test "socketless, the reset control is a link to the page with its view params removed" do
    to = &("/status?" <> Plug.Conn.Query.encode(&1))
    env = [sources: sources(), registry: @registry, now: @now, ceiling: 1_000]
    {:ok, validated} = Surface.validate(surface(), @registry, sources())
    {:ok, fresh} = State.new(validated)

    moved = fresh |> apply!(sort("host", "desc")) |> apply!(brush(%{from: 1, to: 2}))
    params = State.persist(moved, Url, %{"page" => "2"})
    assert %{"status" => %{"services.sort" => "host"}} = params

    html =
      Surface.render(
        validated,
        env ++ [state: moved, mode: :socketless, links: [params: params, to: to]]
      )
      |> html()

    # The reset is a link to the plain page, the visit's other params kept.
    assert [href] = Regex.run(~r/<a href="([^"]*)">Reset<\/a>/, html, capture: :all_but_first)
    assert href == "/status?page=2"

    # Following it restores nothing of the view: the starting page.
    {:ok, followed, []} = State.restore(fresh, Url, %{"page" => "2"})
    assert followed == fresh

    started = Surface.render(validated, env ++ [state: fresh, mode: :socketless]) |> html()

    assert Surface.render(validated, env ++ [state: followed, mode: :socketless]) |> html() ==
             started

    # Connected it is the button again.
    live =
      Surface.render(
        validated,
        env ++ [state: moved, mode: :live, links: [params: params, to: to]]
      )

    assert html(live) =~ ~s(<button type="button" phx-click="mw-event")
  end

  describe "with external data" do
    @tag verifies: "state-reset-legal"
    test "an initial no longer legal falls back to nil, reported, and is never written" do
      fresh = state()
      {:ok, moved, _changed, []} = State.put(fresh, %{"host" => "b"})

      # The initial, "a", is still legal: it is written.
      legal = %{"host" => MapSet.new(["a", "b"])}
      assert {:ok, reset, ["host"], []} = State.reset(moved, ["host"], legal: legal)
      assert State.get(reset, "host") == {:ok, "a"}

      # "a" is gone from the data. The declared default is the literal initial, "a"
      # itself, so the fallback is nil, reported.
      assert {:ok, reset, ["host"], dropped} =
               State.reset(moved, ["host"], legal: %{"host" => ["b", "c"]})

      assert dropped == [{[:state, "host"], {:not_allowed, "a"}}]
      assert State.get(reset, "host") == {:ok, nil}

      # Through apply/3 the same fallback, answered validly with the changed names and no
      # drop; never an illegal value.
      assert {:ok, applied, changed} = State.apply(moved, press(), legal: %{"host" => ["b", "c"]})
      assert changed == ["host"] and State.get(applied, "host") == {:ok, nil}

      # With no legal values given the initial is the fresh page's own.
      assert {:ok, unchecked, ["host"], []} = State.reset(moved, ["host"])
      assert State.get(unchecked, "host") == {:ok, "a"}
    end

    @tag verifies: "state-reset-legal"
    test "an initial from a page param no longer legal falls back to nil" do
      surface =
        built("status",
          state: %{
            "host" => %{type: :category, values_from: "services.host", initial: {:param, "host"}}
          },
          cells: [{"test.button", name: "reset", actions: [%{on: "press", reset: ["host"]}]}]
        )

      {:ok, validated} = Surface.validate(surface, @registry, sources())
      {:ok, state} = State.new(validated, params: %{"host" => "c"})

      # A param's initial has no literal default to fall back to: nil.
      assert {:ok, reset, ["host"], [{[:state, "host"], {:not_allowed, "c"}}]} =
               State.reset(state, ["host"], legal: %{"host" => ["a"]})

      assert State.get(reset, "host") == {:ok, nil}
    end

    @tag verifies: "state-reset-legal"
    test "a live runtime gives apply/3 legal: for the names writes/2 answers, so a reset's initial is judged" do
      rows = for host <- ["b", "c"], do: %{"t" => @now, "v" => 1.0, "host" => host}
      live = %{"services" => {%Rows{rows: rows, name: "services"}, nil}}
      {:ok, validated} = Surface.validate(surface(), @registry, live)
      {:ok, fresh} = State.new(validated)
      {:ok, moved, _changed, []} = State.put(fresh, %{"host" => "b", "filter" => "x"})

      # The runtime asks which states the event writes, and reads legal values for those
      # alone: the reset's targets are among them, "host" included, in name order.
      assert {:ok, writes} = State.writes(moved, press())
      names = for {_scope, _instance, name} <- writes, do: name
      assert names == @view

      {:ok, all} = Surface.legal(validated, sources: live, now: @now)
      legal = Map.take(all, names)
      assert Map.keys(legal) == ["host"]

      # "a", the initial, is gone from the data: it falls back to nil, never written.
      assert {:ok, reset, changed} = State.apply(moved, press(), legal: legal)
      assert changed == ["filter", "host"]
      assert State.get(reset, "host") == {:ok, nil}

      # reset/3 with the same legal: reports the drop the apply applied.
      assert {:ok, ^reset, ^changed, [{[:state, "host"], {:not_allowed, "a"}}]} =
               State.reset(moved, :view, legal: legal)
    end

    @tag verifies: "state-reset-legal"
    test "a relative window resets to one resolved against each fetch's now, not the load time" do
      {:ok, validated} = Surface.validate(surface(), @registry, sources(self()))
      {:ok, fresh} = State.new(validated)

      # A page whose window starts relative: the last hour. The state holds the
      # declaration, never the times it resolved to when the page loaded.
      fresh = %{fresh | initial: Map.put(fresh.initial, "window", %{last: 3600})}
      fresh = %{fresh | values: Map.put(fresh.values, "window", %{last: 3600})}

      brushed =
        apply!(fresh, brush(%{from: ~U[2026-01-01 00:00:00Z], to: ~U[2026-01-02 00:00:00Z]}))

      assert {:ok, reset, ["window"]} = State.apply(brushed, press())
      assert State.get(reset, "window") == {:ok, %{last: 3600}}

      later = DateTime.add(@now, 86_400)

      for now <- [@now, later] do
        Surface.fetch(validated, sources: sources(self()), now: now, ceiling: 1_000, state: reset)
        assert_received {:request, "services", %{window: [from, to]}}
        assert DateTime.compare(to, now) == :eq
        assert DateTime.compare(from, DateTime.add(now, -3600)) == :eq
      end
    end
  end

  # Measured 2026-11-19, Macaw.Test.Work: a view's reset cost 180 reductions beside 10
  # page states and beside 1,000, a named one 213 on each.
  @tag verifies: "state-reset-cost"
  test "a view's reset costs the same beside 10 other states and 1,000, and a named one too" do
    few = many_state(10)
    many = many_state(1_000)

    for target <- [:view, ["filter"]] do
      {:ok, moved_few, _changed, []} = State.put(few, %{"filter" => "x"})
      {:ok, moved_many, _changed, []} = State.put(many, %{"filter" => "x"})

      {small, {:ok, _s, ["filter"], []}} =
        Work.reductions(fn -> State.reset(moved_few, target) end)

      {large, {:ok, _s, ["filter"], []}} =
        Work.reductions(fn -> State.reset(moved_many, target) end)

      assert large <= small * 1.1,
             "#{inspect(target)} cost #{large} reductions beside 1,000 states, #{small} beside 10"
    end
  end

  # A surface of a few view states beside `n` page states.
  defp many_state(n) do
    page = Map.new(1..n, &{"p#{&1}", %{type: :number, initial: 0, scope: :page}})

    surface =
      built("status",
        state: Map.put(page, "filter", %{type: :text}),
        cells: [{"test.button", name: "reset", actions: [%{on: "press", reset: :view}]}]
      )

    {:ok, validated} = Surface.validate(surface, @registry, sources())
    {:ok, state} = State.new(validated)
    state
  end
end
