defmodule Macaw.StateSelectionTest do
  # The selection handed to a cell's fields (spec/03 §1.7), through the surface's links
  # (spec/03 §7): written in canonical names, and handed to each cell reading it
  # in its own identity fields, in macaw_frame 05 §7.1's shape.
  use ExUnit.Case, async: true

  alias Macaw.{Registry, State, Surface}
  alias Macaw.Data.{Event, Schema}
  alias Macaw.State.Persistence.Url
  alias Macaw.Test.Rows

  @now ~U[2026-11-16 12:00:00Z]

  defmodule Picks do
    @moduledoc false
    # A contained component over one slot that picks, recording each selection handed to it.
    use Macaw.Component, name: "test.picks", kinds: [:content]

    @impl true
    def declarations(_settings),
      do:
        {:ok,
         slots: %{"rows" => %{}},
         events: ["pick"],
         writes: %{"selection" => :identity},
         isolation: :contained}

    @impl true
    def init(_settings, _context), do: %{handed: []}
    @impl true
    def delivery(value, _slot, _delivery), do: value
    @impl true
    def size(value, _size), do: value
    @impl true
    def bound(value, "selection", selection), do: %{value | handed: value.handed ++ [selection]}
    def bound(value, _name, _new), do: value

    @impl true
    def render(:content, %{value: value}), do: {:safe, "<p>#{inspect(value.handed)}</p>"}
  end

  defmodule TwoPicks do
    @moduledoc false
    # A contained component over two slots, recording each selection handed to it.
    use Macaw.Component, name: "test.two_picks", kinds: [:content]

    @impl true
    def declarations(_settings),
      do: {:ok, slots: %{"one" => %{}, "two" => %{}}, isolation: :contained}

    @impl true
    def init(_settings, _context), do: %{handed: []}
    @impl true
    def delivery(value, _slot, _delivery), do: value
    @impl true
    def size(value, _size), do: value
    @impl true
    def bound(value, "selection", selection), do: %{value | handed: value.handed ++ [selection]}
    def bound(value, _name, _new), do: value

    @impl true
    def render(:content, %{value: value}), do: {:safe, "<p>#{inspect(value.handed)}</p>"}
  end

  defmodule Package do
    @moduledoc false
    def __members__, do: [Picks, TwoPicks]
  end

  @registry Registry.new!([Macaw.Builtin, Package])

  defp schema(fields), do: Schema.new!(Map.put(fields, "v", %{type: :number}))

  defp sources do
    schemas = %{
      "names" => schema(%{"name" => %{type: :text, identity: true}}),
      "svcs" => schema(%{"svc" => %{type: :text, identity: true}}),
      "services" => schema(%{"service" => %{type: :text, identity: true}}),
      "pairs" =>
        schema(%{
          "host" => %{type: :text, identity: true},
          "region" => %{type: :text, identity: true}
        }),
      "codes" => schema(%{"code" => %{type: :number, identity: true}}),
      "plain" => schema(%{"label" => %{type: :text}})
    }

    Map.new(schemas, fn {name, schema} -> {name, {%Rows{schema: schema, name: name}, nil}} end)
  end

  @links %{"name" => "service", "svc" => "service"}

  defp cells do
    %{
      "picker" => %{component: "test.picks", source: "svcs"},
      "a" => %{component: "test.picks", source: "names"},
      "b" => %{component: "test.picks", source: "services"},
      "c" => %{component: "test.picks", source: "pairs"},
      "both" => %{
        component: "test.two_picks",
        slots: %{"one" => %{source: "names"}, "two" => %{source: "svcs"}}
      },
      "table" => %{component: "macaw.table", source: "names"},
      "plain" => %{component: "test.picks", source: "plain"}
    }
  end

  @order ["picker", "a", "b", "c", "both", "table", "plain"]

  defp surface(attrs \\ []) do
    Surface.new(
      Keyword.merge(
        [name: "status", layout: {:stack, order: @order}, cells: cells(), links: @links],
        attrs
      )
    )
  end

  defp validated(attrs \\ []) do
    {:ok, s} = surface(attrs)
    {:ok, v} = Surface.validate(s, @registry, sources())
    v
  end

  defp pick(state, identity, cell \\ "picker") do
    {:ok, event} =
      Event.new(
        name: "pick",
        instance: "status-#{cell}",
        identity: identity,
        initiator: :visitor,
        time: @now
      )

    State.apply(state, event)
  end

  # Each contained cell's value as cells/3 builds it from its transitions at the state.
  defp handed(v, state) do
    env = [sources: sources(), now: @now, ceiling: 1_000, state: state]
    {:ok, cells} = Surface.cells(v, Surface.fetch(v, env), env)

    for %{name: name, assigns: %{value: %{handed: handed}}} <- cells,
        into: %{},
        do: {name, handed}
  end

  @tag verifies: "state-selection-fields"
  test "a contained cell over a source with an identity is handed the selection in its fields, through bound/3" do
    v = validated()
    {:ok, st} = State.new(v)

    # Nothing selected: every handed cell is handed nil, and no transition runs.
    for cell <- ["picker", "a", "b", "c", "both"],
        do: assert(State.selection(st, cell) == {:ok, nil})

    assert handed(v, st) == %{
             "picker" => [],
             "a" => [],
             "b" => [],
             "c" => [],
             "both" => [],
             "plain" => []
           }

    # A pick on svc writes the canonical service, and each cell is handed it in its own
    # fields: a linked field holds it as the canonical one does.
    {:ok, picked, ["selection"]} = pick(st, %{"svc" => "api"})
    assert State.get(picked, "selection") == {:ok, %{"service" => "api"}}

    assert State.selection(picked, "picker") == {:ok, [%{fields: ["svc"], value: "api"}]}
    assert State.selection(picked, "a") == {:ok, [%{fields: ["name"], value: "api"}]}
    assert State.selection(picked, "b") == {:ok, [%{fields: ["service"], value: "api"}]}

    assert State.selection(picked, "both") ==
             {:ok, [%{fields: ["name", "svc"], value: "api"}]}

    # The pairs cell has no field of service: none of its rows can hold it.
    assert State.selection(picked, "c") == {:ok, nil}

    # A pure cell over an identity is handed it too, for its context (§1.7.7); a cell with
    # no identity field is handed none.
    assert State.selection(picked, "table") == {:ok, [%{fields: ["name"], value: "api"}]}
    assert State.selection(picked, "plain") == :error
    assert State.selection(picked, "nope") == :error

    # Rendering at the state runs bound/3 once with what selection/2 answers, and only where
    # there is a selection to hand.
    assert handed(v, picked) == %{
             "picker" => [[%{fields: ["svc"], value: "api"}]],
             "a" => [[%{fields: ["name"], value: "api"}]],
             "b" => [[%{fields: ["service"], value: "api"}]],
             "c" => [],
             "both" => [[%{fields: ["name", "svc"], value: "api"}]],
             "plain" => []
           }
  end

  @tag verifies: "state-selection-fields"
  test "a composite selection is one entry per field in name order; a scalar one over several identities is nil" do
    v = validated()
    {:ok, st} = State.new(v)

    {:ok, composite, ["selection"]} = pick(st, %{"region" => "eu", "host" => "h1"}, "c")

    assert State.selection(composite, "c") ==
             {:ok, [%{fields: ["host"], value: "h1"}, %{fields: ["region"], value: "eu"}]}

    # A cell with no field for host and region is handed nil.
    assert State.selection(composite, "a") == {:ok, nil}

    # A scalar selection names no field: one entry over a cell's one identity, nil over two.
    {:ok, scalar, ["selection"], []} = State.put(st, %{"selection" => "api"})
    assert State.selection(scalar, "a") == {:ok, [%{fields: ["name"], value: "api"}]}
    assert State.selection(scalar, "both") == {:ok, [%{fields: ["name", "svc"], value: "api"}]}
    assert State.selection(scalar, "c") == {:ok, nil}
  end

  @tag verifies: "state-selection-fields"
  test "affected/2 renders the handed cells when selection changes" do
    v = validated()
    {:ok, st} = State.new(v)

    assert State.affected(st, ["selection"]) == %{
             fetch: [],
             render: ["picker", "a", "b", "c", "both", "table"]
           }

    # A surface with no cell over an identity renders nothing again for it.
    plain =
      validated(
        cells: %{"plain" => %{component: "test.picks", source: "plain"}},
        layout: {:stack, order: ["plain"]},
        links: %{}
      )

    {:ok, st} = State.new(plain)
    assert State.affected(st, ["selection"]) == %{fetch: [], render: []}
  end

  @tag verifies: "state-links-selection"
  test "links build, validate and round-trip through the map and JSON forms" do
    {:ok, s} = surface()
    assert s.links == @links

    assert Surface.from_map(Surface.to_map(s)) == {:ok, s}
    {:ok, json} = Surface.to_json(s)
    assert Surface.from_json(json) == {:ok, s}
    assert JSON.decode!(json)["surface"]["links"] == @links

    # An atom is read as its spelling; no links are written as none.
    {:ok, atoms} = surface(links: %{name: :service, svc: "service"})
    assert atoms.links == @links
    {:ok, none} = surface(links: %{})
    refute Map.has_key?(Surface.to_map(none).surface, :links)
  end

  @tag verifies: "state-links-selection"
  test "bad links are faults at their paths, all at once" do
    assert {:error, [{[:links], {:type, :map}}]} = surface(links: ["name"])

    assert surface(links: %{"name" => "", "svc" => 3, "a" => "b", "b" => "c"}) ==
             {:error,
              [
                {[:links, "a"], {:chain, "b"}},
                {[:links, "name"], {:type, :name}},
                {[:links, "svc"], {:type, :name}}
              ]}

    {:ok, s} =
      surface(
        cells: Map.put(cells(), "codes", %{component: "test.picks", source: "codes"}),
        layout: {:stack, order: @order ++ ["codes"]},
        links: %{"label" => "service", "code" => "service", "name" => "service"}
      )

    assert {:error, faults} = Surface.validate(s, @registry, sources())

    assert faults == [
             {[:links, "code"], {:link_type, "service"}},
             {[:links, "label"], {:not_identity, "label"}},
             {[:links, "name"], {:link_type, "service"}}
           ]
  end

  @tag verifies: "state-links-selection"
  test "a pick on a linked field writes the canonical name, and two linked fields disagreeing are refused" do
    v = validated()
    {:ok, st} = State.new(v)

    {:ok, picked, ["selection"]} = pick(st, %{"svc" => "api"})
    assert State.get(picked, "selection") == {:ok, %{"service" => "api"}}

    # Two fields of one canonical name agreeing are one; disagreeing, no identity.
    assert {:ok, same, ["selection"]} = pick(st, %{"svc" => "api", "name" => "api"})
    assert State.get(same, "selection") == {:ok, %{"service" => "api"}}

    assert pick(picked, %{"svc" => "api", "name" => "web"}) ==
             {:error, [{[:state, "selection"], {:type, :identity}}]}

    assert State.get(picked, "selection") == {:ok, %{"service" => "api"}}

    # put/2 and restore/3 hold it in canonical names too, and it round-trips the URL.
    {:ok, put, ["selection"], []} = State.put(st, %{"selection" => %{"name" => "api"}})
    assert put.values == picked.values

    params = State.persist(picked, Url, %{})
    assert params["status"] == %{"selection" => %{"service" => "api"}}
    assert {:ok, restored, []} = State.restore(st, Url, params)
    assert restored.values == picked.values

    assert {:ok, linked, []} =
             State.restore(st, Url, %{"status" => %{"selection" => %{"svc" => "api"}}})

    assert linked.values == picked.values

    # A cell whose identity field links to service is handed it.
    assert State.selection(restored, "a") == {:ok, [%{fields: ["name"], value: "api"}]}
  end
end
