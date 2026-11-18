defmodule Macaw.PureSelectionTest do
  # The selection in a pure component's context (spec/03 §1.7.7, macaw_component 02 §2):
  # the core puts it in the context of each :pure cell whose slots' sources declare
  # identity fields, in the cell's own fields through the surface's links, renders those
  # cells again when it changes, and the row-reading built-ins draw the row holding it
  # :selected and every other :muted. Every other cell is built as it was.
  use ExUnit.Case, async: true

  alias Macaw.{Registry, State, Surface}
  alias Macaw.Builtin.{Feed, Record, StatusGrid, Table}
  alias Macaw.Component.{Assigns, Context}
  alias Macaw.Data.{Delivery, Event, Schema}
  alias Macaw.Test.Rows

  @now ~U[2026-11-18 12:00:00Z]

  defmodule Chart do
    @moduledoc false
    # A contained component that picks a host, as a chart does: it writes the selection.
    use Macaw.Component, name: "test.chart", kinds: [:content]

    @impl true
    def declarations(_settings),
      do:
        {:ok,
         slots: %{"rows" => %{}},
         events: ["pick"],
         writes: %{"selection" => :identity},
         isolation: :contained}

    @impl true
    def init(_settings, _context), do: %{}
    @impl true
    def delivery(value, _slot, _delivery), do: value
    @impl true
    def size(value, _size), do: value
    @impl true
    def bound(value, _name, _new), do: value
    @impl true
    def render(:content, _assigns), do: {:safe, "<p>chart</p>"}
  end

  defmodule Seen do
    @moduledoc false
    # A pure component that shows the selection its context carries.
    use Macaw.Component, name: "test.seen", kinds: [:content]

    @impl true
    def declarations(_settings), do: {:ok, slots: %{"rows" => %{}}}

    @impl true
    def render(:content, %{context: context}),
      do: {:safe, "<p>#{inspect(for e <- context.selection || [], do: {e.fields, e.value})}</p>"}
  end

  defmodule Package do
    @moduledoc false
    def __members__, do: [Chart, Seen]
  end

  @registry Registry.new!([Macaw.Builtin, Package])

  @hosts Schema.new!(%{
           "t" => %{type: :time},
           "v" => %{type: :number},
           "host" => %{type: :category, identity: true}
         })

  @nodes Schema.new!(%{"v" => %{type: :number}, "node" => %{type: :category, identity: true}})
  @plain Schema.new!(%{"v" => %{type: :number}, "label" => %{type: :text}})

  defp rows(field),
    do:
      for(
        {name, i} <- Enum.with_index(["api", "web", "db"]),
        do: %{field => name, "v" => i, "t" => DateTime.add(@now, i, :second)}
      )

  defp sources do
    %{
      "hosts" => {%Rows{schema: @hosts, name: "hosts", rows: rows("host")}, nil},
      "nodes" => {%Rows{schema: @nodes, name: "nodes", rows: rows("node")}, nil},
      "plain" => {%Rows{schema: @plain, name: "plain", rows: [%{"label" => "a", "v" => 1}]}, nil}
    }
  end

  @order ["chart", "table", "linked", "seen", "plain", "plain_table"]

  defp validated do
    {:ok, s} =
      Surface.new(
        name: "status",
        layout: {:stack, order: @order},
        links: %{"node" => "host"},
        cells: %{
          "chart" => %{component: "test.chart", source: "hosts"},
          "table" => %{
            component: "macaw.table",
            source: "hosts",
            settings: %{"identity" => "host"}
          },
          "linked" => %{component: "macaw.table", source: "nodes"},
          "seen" => %{component: "test.seen", source: "nodes"},
          "plain" => %{component: "test.seen", source: "plain"},
          "plain_table" => %{component: "macaw.table", source: "plain"}
        }
      )

    {:ok, v} = Surface.validate(s, @registry, sources())
    v
  end

  defp pick(state, host) do
    {:ok, event} =
      Event.new(
        name: "pick",
        instance: "status-chart",
        identity: %{"host" => host},
        initiator: :visitor,
        time: @now
      )

    State.apply(state, event)
  end

  # Each cell's context and its markup, rendered at the state.
  defp rendered(v, state) do
    env = [sources: sources(), now: @now, ceiling: 1_000, state: state]
    {:ok, cells} = Surface.cells(v, Surface.fetch(v, env), env)

    Map.new(cells, fn %{name: name, module: module, assigns: assigns} ->
      html =
        module.render(:content, assigns) |> Phoenix.HTML.Safe.to_iodata() |> IO.iodata_to_binary()

      {name, %{context: assigns.context, html: html}}
    end)
  end

  # Each table row's opening tag.
  defp trs(html), do: Regex.scan(~r/<tr[^>]*>/, html) |> List.flatten() |> tl()

  @tag verifies: "pure-selection-context"
  test "a pure table sharing a chart's identity marks the selected row and mutes the rest" do
    v = validated()
    {:ok, st} = State.new(v)
    {:ok, picked, ["selection"]} = pick(st, "web")
    cells = rendered(v, picked)

    # The context carries the selection in the cell's own fields, through the links.
    assert cells["table"].context.selection == [%{fields: ["host"], value: "web"}]
    assert cells["linked"].context.selection == [%{fields: ["node"], value: "web"}]
    assert cells["seen"].html == ~s(<p>[{["node"], "web"}]</p>)

    [api, web, db] = trs(cells["table"].html)
    assert api =~ ~s(class="mw-muted")
    assert web =~ ~s(class="mw-selected" aria-current="true")
    assert db =~ ~s(class="mw-muted")
    refute api =~ "aria-current"

    # A linked field holds it as the canonical one does, in a table with no select button.
    assert trs(cells["linked"].html) == [
             ~s(<tr class="mw-muted">),
             ~s(<tr class="mw-selected" aria-current="true">),
             ~s(<tr class="mw-muted">)
           ]

    # A pick no row holds mutes every row.
    {:ok, none, ["selection"]} = pick(picked, "nope")
    assert Enum.all?(trs(rendered(v, none)["linked"].html), &(&1 == ~s(<tr class="mw-muted">)))
  end

  @tag verifies: "pure-selection-context"
  test "a pure cell with no identity field renders unchanged" do
    v = validated()
    {:ok, st} = State.new(v)
    {:ok, picked, ["selection"]} = pick(st, "web")
    before = rendered(v, st)
    cells = rendered(v, picked)

    assert State.selection(picked, "plain") == :error
    assert State.selection(picked, "plain_table") == :error

    for name <- ["plain", "plain_table"] do
      assert cells[name].context.selection == nil
      assert cells[name] == before[name]
    end

    assert cells["plain"].html == "<p>[]</p>"
  end

  @tag verifies: "pure-selection-context"
  test "a selection change re-renders exactly the cells that read it" do
    v = validated()
    {:ok, st} = State.new(v)
    {:ok, picked, ["selection"]} = pick(st, "web")

    readers = ["chart", "table", "linked", "seen"]
    assert State.affected(picked, ["selection"]) == %{fetch: [], render: readers}

    # Those and only those render otherwise: the chart is contained and draws none here.
    before = rendered(v, st)
    after_pick = rendered(v, picked)

    changed = for name <- @order, before[name].html != after_pick[name].html, do: name
    assert changed == ["table", "linked", "seen"]
  end

  @tag verifies: "pure-selection-context"
  test "the existing renders are byte-identical when nothing is selected" do
    v = validated()
    {:ok, st} = State.new(v)
    cells = rendered(v, st)

    for {name, %{context: context}} <- cells do
      assert context.selection == nil, name
      # The context is the one built without the field.
      assert context == %{context | selection: nil}
    end

    refute Enum.any?(cells, fn {_name, %{html: html}} -> html =~ ~r/mw-selected|mw-muted/ end)

    # A context handed nil renders each built-in as one built without the field does.
    for {module, delivery, settings, bindings} <- builtins() do
      assert html(module, delivery, settings, bindings, []) ==
               html(module, delivery, settings, bindings, selection: nil)
    end
  end

  # -- the built-ins ---------------------------------------------------------------------

  @grid Schema.new!(%{
          "host" => %{type: :category, identity: true},
          "state" => %{type: :category, status: %{"up" => :good}}
        })

  defp grid_rows,
    do: [
      %{"host" => "api", "state" => "up"},
      %{"host" => "db", "state" => "up"},
      %{"host" => "web", "state" => "up"}
    ]

  defp feed_rows,
    do:
      for(
        {host, i} <- Enum.with_index(["web", "api", "db"]),
        do: %{"t" => DateTime.add(@now, -i, :second), "title" => host, "host" => host}
      )

  defp builtins do
    grid = Delivery.new!(grid_rows(), types: %{"host" => :category, "state" => :category})

    feed =
      Delivery.new!(feed_rows(),
        types: %{"t" => :time, "title" => :text, "host" => :category}
      )

    table = Delivery.new!(grid_rows(), types: %{"host" => :category, "state" => :category})

    [
      {Table, table, %{"identity" => "host"}, %{}},
      {StatusGrid, grid, %{}, %{"rows" => %{"name" => "host", "status" => "state"}}},
      {Feed, feed, %{}, %{"rows" => %{"t" => "t", "title" => "title"}}},
      {Record, table, %{"identity" => "web"}, %{}}
    ]
  end

  defp html(module, delivery, settings, bindings, extra) do
    {:ok, settings} = Macaw.Component.settings(module, settings)
    {:ok, declarations} = Macaw.Component.declarations(module, settings)

    {:ok, context} =
      Context.new(
        [
          mode: :live,
          instance: "c",
          size: {600, 400},
          now: @now,
          bindings: bindings,
          schemas: %{"rows" => @grid}
        ] ++ extra
      )

    {:ok, assigns} =
      Assigns.new(
        context: context,
        settings: settings,
        declarations: declarations,
        drawn: :live,
        deliveries: %{"rows" => delivery},
        value: nil
      )

    module.render(:content, assigns) |> Phoenix.HTML.Safe.to_iodata() |> IO.iodata_to_binary()
  end

  @web [selection: [%{fields: ["host"], value: "web"}]]

  defp builtin(module), do: Enum.find(builtins(), &(elem(&1, 0) == module))

  defp draw(module, extra) do
    {m, d, s, b} = builtin(module)
    html(m, d, s, b, extra)
  end

  @tag verifies: "table-selection"
  test "the table draws the row holding the selection selected and the rest muted, its ids kept" do
    assert draw(Table, @web) |> trs() == [
             ~s(<tr id="c-r-YXBp" class="mw-muted">),
             ~s(<tr id="c-r-ZGI" class="mw-muted">),
             ~s(<tr id="c-r-d2Vi" class="mw-selected" aria-current="true">)
           ]

    assert Table.stylesheet() =~ ".mw-table tr.mw-selected{"
    assert Table.stylesheet() =~ ".mw-table tr.mw-muted{"
  end

  @tag verifies: "table-selection"
  test "a table row matches as Context.selected?/2 matches it: an atom as its spelling, a composite by every field" do
    atoms =
      Delivery.new!([%{"host" => :web, "zone" => "a"}, %{"host" => :web, "zone" => "b"}],
        types: %{"host" => :category, "zone" => :category}
      )

    both = [selection: [%{fields: ["host"], value: "web"}, %{fields: ["zone"], value: "b"}]]

    assert html(Table, atoms, %{}, %{}, @web) |> trs() ==
             [
               ~s(<tr class="mw-selected" aria-current="true">),
               ~s(<tr class="mw-selected" aria-current="true">)
             ]

    assert html(Table, atoms, %{}, %{}, both) |> trs() ==
             [~s(<tr class="mw-muted">), ~s(<tr class="mw-selected" aria-current="true">)]
  end

  @tag verifies: "status-grid-selection"
  test "the status grid draws the tile holding the selection selected and the rest muted" do
    tiles = Regex.scan(~r/<li [^>]*>/, draw(StatusGrid, @web)) |> List.flatten()

    assert tiles == [
             ~s(<li class="mw-status-tile mw-status-good mw-muted" id="c-s-YXBp">),
             ~s(<li class="mw-status-tile mw-status-good mw-muted" id="c-s-ZGI">),
             ~s(<li class="mw-status-tile mw-status-good mw-selected" id="c-s-d2Vi" aria-current="true">)
           ]

    assert StatusGrid.stylesheet() =~ ".mw-status-tile.mw-selected{"
    assert StatusGrid.stylesheet() =~ ".mw-status-tile.mw-muted{"
  end

  @tag verifies: "feed-selection"
  test "the feed draws the item holding the selection selected and the rest muted" do
    items = Regex.scan(~r/<li [^>]*>/, draw(Feed, @web)) |> List.flatten()

    assert items == [
             ~s(<li class="mw-feed-item mw-selected" aria-current="true">),
             ~s(<li class="mw-feed-item mw-muted">),
             ~s(<li class="mw-feed-item mw-muted">)
           ]

    assert Feed.stylesheet() =~ ".mw-feed-item.mw-selected{"
    assert Feed.stylesheet() =~ ".mw-feed-item.mw-muted{"
  end

  @tag verifies: "record-selection"
  test "the record is selected when its row holds the selection, else muted" do
    assert draw(Record, @web) =~ ~s(<div class="mw-record mw-selected" aria-current="true">)

    api = [selection: [%{fields: ["host"], value: "api"}]]
    assert draw(Record, api) =~ ~s(<div class="mw-record mw-muted">)

    assert Record.stylesheet() =~ ".mw-record.mw-selected{"
    assert Record.stylesheet() =~ ".mw-record.mw-muted{"
  end
end
