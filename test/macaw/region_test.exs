defmodule Macaw.RegionTest do
  # A region's declaration and what its content's state keeps across a change (spec/06
  # §4): a persistent region keeps its own scopes across a navigation, and a refilled
  # region's returning content has its :region state gone and its :session state back.
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Macaw.{Region, Registry, State, Surface}
  alias Macaw.Data.Event
  alias Macaw.Test.Rows

  doctest Macaw.Region

  @now ~U[2026-11-18 12:00:00Z]
  @registry Registry.new!([Macaw.Builtin])

  @state %{
    "sort" => %{type: :text},
    "filter" => %{type: :text, scope: :page},
    "scroll" => %{type: :number, scope: :region},
    "menu" => %{type: :text, scope: :session},
    "measures" => %{type: :category, values: ["metric", "imperial"], scope: :viewer},
    "pick" => %{type: :text, scope: :shared}
  }

  @names ~w(sort filter scroll menu measures pick)

  @instances %{page: "/p/exio", region: "sidebar", session: "visit-1", viewer: "viewer-7"}

  defp validated do
    {:ok, surface} =
      Surface.new(
        name: "toc",
        layout: {:stack, order: ["t"]},
        state: @state,
        cells: %{
          "t" => %{
            component: "macaw.table",
            source: "services",
            actions: for(n <- @names, do: %{on: "sort", set: n, value: {:event, [:value, n]}})
          }
        }
      )

    {:ok, validated} = Surface.validate(surface, @registry, %{"services" => {%Rows{}, nil}})
    validated
  end

  defp written do
    {:ok, fresh} = State.new(validated(), instances: @instances)

    values = %{
      "sort" => "v",
      "filter" => "f",
      "scroll" => 40,
      "menu" => "open",
      "measures" => "imperial",
      "pick" => "api"
    }

    {:ok, event} =
      Event.new(name: "sort", instance: "toc-t", value: values, initiator: :visitor, time: @now)

    {:ok, state, _changed} = State.apply(fresh, event)
    {fresh, state}
  end

  @tag verifies: "pages-persistent-declare"
  test "a region builds, round-trips through node/1 and refuses every bad key by path" do
    assert Region.new(name: "sidebar") == {:ok, %Region{name: "sidebar", persistent: false}}
    assert {:ok, persistent} = Region.new(%{name: :sidebar, persistent: true})
    assert persistent == %Region{name: "sidebar", persistent: true}

    for region <- [persistent, %Region{name: "main"}],
        do: assert(Region.new(Region.node(region)) == {:ok, region})

    assert Region.node(%Region{name: "main"}) == %{name: "main"}

    assert Region.new(%{persistent: 1, shade: :main}) ==
             {:error,
              [
                {[:name], :required},
                {[:persistent], {:type, :boolean}},
                {[:shade], :unknown_key}
              ]}

    assert Region.new(name: "Side Bar") == {:error, [{[:name], {:type, :name}}]}
    assert Region.new(name: 7) == {:error, [{[:name], {:type, :name}}]}
    assert Region.new("sidebar") == {:error, [{[], {:type, :map}}]}
    assert Region.new([:sidebar]) == {:error, [{[], {:type, :map}}]}

    # No atom is made from a name.
    assert {:ok, %Region{name: "never_an_atom_x9q"}} = Region.new(name: "never_an_atom_x9q")
    assert_raise ArgumentError, fn -> String.to_existing_atom("never_an_atom_x9q") end

    # name?/1 is the rule new/2 holds an instances: region to.
    assert Region.name?("site_menu")
    refute Region.name?("Site Menu")
    refute Region.name?(:site_menu)

    assert State.new(validated(), instances: %{region: "Site Menu"}) ==
             {:error, [{[:instances, :region], {:type, :name}}]}
  end

  @tag verifies: "pages-persistent-follow"
  test "a persistent region keeps its own scopes across a navigation and takes the new page's" do
    region = %Region{name: "sidebar", persistent: true}
    assert Region.kept(region, :navigate) == [:surface, :region, :session, :viewer, :shared]
    assert Region.kept(%{region | persistent: false}, :navigate) == [:session, :viewer, :shared]

    {_fresh, state} = written()

    assert {:ok, moved, ["filter"]} =
             State.follow(state, Region.kept(region, :navigate), %{page: "/p/next"})

    assert State.get(moved, "filter") == {:ok, nil}
    assert State.identity(moved, "filter") == {:ok, {:page, "/p/next", "filter"}}

    for name <- ~w(sort scroll menu measures pick),
        do: assert(State.get(moved, name) == State.get(state, name))

    assert State.identity(moved, "scroll") == {:ok, {:region, "sidebar", "scroll"}}
  end

  @tag verifies: "pages-persistent-follow"
  test "a refilled persistent region's :region state is gone and its :session state returns" do
    region = %Region{name: "sidebar", persistent: true}
    assert Region.kept(region, :refill) == [:page, :session, :viewer, :shared]
    assert Region.kept(%{region | persistent: false}, :refill) == Region.kept(region, :refill)

    {fresh, state} = written()

    # The owners outside the region's content: the visit holds :session, the page :page,
    # the viewer's persistence :viewer and the :shared owner :shared, each by identity.
    owners =
      for scope <- [:page, :session, :viewer, :shared],
          {name, value} <- State.values(state, scope),
          into: %{} do
        {:ok, identity} = State.identity(state, name)
        {identity, value}
      end

    # The content is replaced, then returns: built again by new/2, put its owners' values.
    {:ok, returned} = State.new(validated(), instances: @instances)

    held =
      for {{_scope, _instance, name} = identity, value} <- owners,
          State.identity(returned, name) == {:ok, identity},
          into: %{},
          do: {name, value}

    {:ok, returned, _changed, []} = State.put(returned, held)

    assert State.get(returned, "scroll") == {:ok, nil}
    assert State.get(returned, "sort") == {:ok, nil}
    assert State.get(returned, "menu") == {:ok, "open"}
    assert State.get(returned, "filter") == {:ok, "f"}
    assert State.get(fresh, "menu") == {:ok, nil}

    # follow/3 gives the same state when no owner's value changed meanwhile.
    assert {:ok, ^returned, ["scroll", "sort"]} =
             State.follow(state, Region.kept(region, :refill), %{})
  end

  @tag verifies: "pages-persistent-follow"
  test "follow/3 refuses bad kept and instances, changing nothing" do
    {_fresh, state} = written()

    assert State.follow(state, :page) == {:error, [{[:kept], {:type, :list}}]}

    assert State.follow(state, [:page, :global]) ==
             {:error, [{[:kept, 1], {:enum, State.scopes()}}]}

    assert State.follow(state, [], %{page: "", tenant: "x"}) ==
             {:error,
              [{[:instances, :page], {:type, :string}}, {[:instances, :tenant], :unknown_key}]}

    assert State.follow(state, [], page: "/p") == {:error, [{[:instances], {:type, :map}}]}
    assert {:ok, ^state, []} = State.follow(state, State.held_scopes())
  end

  @tag verifies: "pages-persistent-follow"
  property "follow/3 resets exactly the scopes not kept, over generated states and kept scopes" do
    {_fresh, state} = written()

    check all(kept <- list_of(member_of(State.scopes()), max_length: 7)) do
      assert {:ok, next, changed} = State.follow(state, kept)
      assert changed == Enum.sort(changed)

      for {name, value} <- State.values(state) do
        {:ok, {scope, _instance, ^name}} = State.identity(state, name)
        {:ok, now} = State.get(next, name)

        if scope in kept,
          do: assert(now == value),
          else: assert(now == Map.fetch!(state.initial, name))

        assert name in changed == (now != value)
      end
    end
  end
end
