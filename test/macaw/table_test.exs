defmodule Macaw.TableTest do
  # The built-in table (spec/05 §6.1), through macaw_component's kit too.
  use ExUnit.Case, async: true

  alias Macaw.Builtin.Table
  alias Macaw.Component
  alias Macaw.Component.{Assigns, Context}
  alias Macaw.Data.Delivery

  @now ~U[2026-10-28 12:00:00Z]
  @rows [
    %{"host" => "b", "ms" => 30, "seen" => ~U[2026-10-28 10:00:00Z]},
    %{"host" => "a", "ms" => nil, "seen" => ~U[2026-10-28 11:00:00Z]},
    %{"host" => "c", "ms" => 10, "seen" => nil}
  ]
  @delivery Delivery.new!(@rows, types: %{"host" => :category, "ms" => :number, "seen" => :time})

  use Macaw.Component.Conformance,
    component: Macaw.Builtin.Table,
    now: ~U[2026-10-28 12:00:00Z],
    fixtures: [
      %{
        deliveries: %{
          "rows" =>
            Delivery.new!([%{"host" => "a", "ms" => 1}],
              types: %{"host" => :category, "ms" => :number}
            )
        }
      },
      %{
        settings: %{"identity" => "host", "sort" => "ms", "caption" => "Hosts"},
        deliveries: %{
          "rows" =>
            Delivery.new!([%{"host" => "a b", "ms" => 2}, %{"host" => "c", "ms" => 1}],
              types: %{"host" => :category, "ms" => :number}
            )
        },
        events: ["sort", "select"]
      }
    ]

  defp html(settings, drawn \\ :live, bindings \\ %{}, schemas \\ %{}) do
    {:ok, settings} = Component.settings(Table, settings)
    {:ok, declarations} = Component.declarations(Table, settings)

    {:ok, context} =
      Context.new(
        mode: :socketless,
        instance: "t1",
        size: {600, 320},
        now: @now,
        bindings: bindings,
        schemas: schemas
      )

    {:ok, assigns} =
      Assigns.new(
        context: context,
        settings: settings,
        declarations: declarations,
        drawn: drawn,
        deliveries: %{"rows" => @delivery},
        value: nil
      )

    assigns
    |> then(&Table.render(:content, &1))
    |> Phoenix.HTML.Safe.to_iodata()
    |> IO.iodata_to_binary()
  end

  @tag verifies: "table-declares"
  test "the table's parameters, slot, events, selection, observations, reading load and budget" do
    assert {:ok,
            %{
              "caption" => %{default: "Table"},
              "identity" => %{default: ""},
              "sort" => %{bindable: true},
              "order" => %{values: ["asc", "desc"], bindable: true},
              "first" => %{type: :number, default: 0, bindable: true},
              "remove" => %{type: :text, default: ""}
            }} =
             Component.parameters(Table)

    assert {:ok, d} = Component.declarations(Table, %{})
    assert Map.keys(d.slots) == ["rows"]

    assert %{many: true, optional: true, type: [:time, :number, :category, :text, :color, :point]} =
             d.slots["rows"].requires["columns"]

    assert {d.events, d.writes, d.observes, d.reading} ==
             {["sort", "select", "range", "remove"], %{"selection" => :identity},
              [:activate, :select], :scan}

    assert Component.budget(Table, "rows", %{}, Macaw.Test.Contexts.at({600, 320})) == {:ok, 40}
    assert Component.budget(Table, "rows", %{}, Macaw.Test.Contexts.at({600, 32})) == {:ok, 10}
    assert {:ok, %{name: "macaw.table", kinds: [:content]}} = Component.info(Table)
    assert Table in Macaw.Builtin.__members__()
  end

  @tag verifies: "table-markup"
  test "a caption, scoped sort buttons, rows in delivered or sorted order, nil last" do
    plain = html(%{"caption" => "Hosts <all>"})
    assert plain =~ ~s(<caption>Hosts &lt;all&gt;</caption>)

    assert plain =~
             ~s(<th scope="col"><button type="button" phx-click="mw-event" phx-value-mw="{&quot;instance&quot;:&quot;t1&quot;,&quot;name&quot;:&quot;sort&quot;,&quot;value&quot;:{&quot;order&quot;:&quot;asc&quot;,&quot;sort&quot;:&quot;host&quot;}}" value="host">host</button></th>)

    assert order(plain) == ["b", "a", "c"]

    assert order(html(%{"sort" => "ms"})) == ["c", "b", "a"]
    assert order(html(%{"sort" => "ms", "order" => "desc"})) == ["b", "c", "a"]
    assert order(html(%{"sort" => "seen"})) == ["b", "a", "c"]

    assert html(%{"sort" => "ms", "order" => "desc"}) =~
             ~s(<th scope="col" aria-sort="descending"><button)

    assert html(%{"sort" => "ms"}) =~ ~s(<th scope="col" aria-sort="ascending"><button)

    # Each sort button carries the sort a click gives: the column sorted ascending flips to
    # desc, the one sorted descending and every other column sort ascending (spec/05 §6.1).
    next = fn html, column ->
      [[_, order]] =
        Regex.scan(
          ~r/&quot;order&quot;:&quot;(asc|desc)&quot;,&quot;sort&quot;:&quot;#{column}&quot;/,
          html
        )

      order
    end

    asc = html(%{"sort" => "ms"})
    assert next.(asc, "ms") == "desc" and next.(asc, "host") == "asc"
    desc = html(%{"sort" => "ms", "order" => "desc"})
    assert next.(desc, "ms") == "asc" and next.(desc, "seen") == "asc"

    # Its default actions set sort and order from that value (spec/03 §1.3), and its range
    # event its first row (#440).
    {:ok, declarations} = Macaw.Component.declarations(Macaw.Builtin.Table, %{})

    assert declarations.actions == [
             %{on: "sort", set: "sort", value: {:event, [:value, "sort"]}},
             %{on: "sort", set: "order", value: {:event, [:value, "order"]}},
             %{on: "range", set: "first", value: {:event, [:value, "first"]}}
           ]

    assert order(html(%{"sort" => "nope"})) == ["b", "a", "c"]
    assert plain =~ "<td>2026-10-28T10:00:00Z</td>" and plain =~ "<td></td>"
  end

  @tag verifies: "table-columns"
  test "unbound, the columns are the delivered table's, in its order: name order for map rows" do
    headers =
      for [_, h] <-
            Regex.scan(
              ~r/&quot;sort&quot;:&quot;([^&]+)&quot;}}/,
              html(%{})
            ),
          do: h

    {:ok, table} = Macaw.Data.Delivery.table(@delivery)
    assert headers == Macaw.Data.Table.names(table)
    assert headers == Enum.sort(Map.keys(hd(@rows)))
  end

  @tag verifies: "table-columns"
  test "the columns role chooses the columns and their order; unbound shows every column" do
    headers = fn html ->
      for [_, h] <-
            Regex.scan(
              ~r/&quot;sort&quot;:&quot;([^&]+)&quot;}}/,
              html
            ),
          do: h
    end

    assert headers.(html(%{})) == ["host", "ms", "seen"]

    chosen = html(%{"identity" => "host"}, :live, %{"rows" => %{"columns" => ["seen", "host"]}})
    assert headers.(chosen) == ["seen", "host"]
    refute chosen =~ "<td>30</td>"

    # The first shown cell holds the select button, whichever column it is.
    assert chosen =~
             ~s(<td><button type="button" phx-click="mw-event" phx-value-mw="{&quot;identity&quot;:{&quot;host&quot;:&quot;b&quot;},&quot;instance&quot;:&quot;t1&quot;,&quot;name&quot;:&quot;select&quot;,&quot;value&quot;:&quot;b&quot;}" value="b">Select b</button> 2026-10-28T10:00:00Z</td><td>b</td>)

    # Sorting by a field not shown still sorts.
    sorted = html(%{"sort" => "ms"}, :live, %{"rows" => %{"columns" => ["host"]}})
    assert sorted =~ "<td>c</td></tr><tr><td>b</td></tr><tr><td>a</td>"
  end

  @tag verifies: "table-columns"
  test "a surface binds the columns; a field its source lacks is a fault at validation" do
    sources = %{
      "lat" => {%Macaw.Test.Rows{rows: [%{"t" => @now, "v" => 1.0, "host" => "a"}]}, nil}
    }

    registry = Macaw.Registry.new!([Macaw.Builtin])

    surface = fn columns ->
      {:ok, s} =
        Macaw.Surface.new(
          name: "hosts",
          cells: %{
            "t" => %{
              component: "macaw.table",
              place: %{x: 0, y: 0, w: 12, h: 4},
              slots: %{"rows" => %{source: "lat", fields: %{"columns" => columns}}}
            }
          }
        )

      s
    end

    {:ok, v} = Macaw.Surface.validate(surface.(["host", "v"]), registry, sources)

    html =
      v
      |> Macaw.Surface.render(sources: sources, now: @now, ceiling: 1_000)
      |> Phoenix.HTML.safe_to_string()

    assert html =~
             ~s|value="host">host</button></th><th scope="col"><button type="button" phx-click="mw-event" phx-value-mw="{&quot;instance&quot;:&quot;hosts-t&quot;,&quot;name&quot;:&quot;sort&quot;,&quot;value&quot;:{&quot;order&quot;:&quot;asc&quot;,&quot;sort&quot;:&quot;v&quot;}}" value="v">v (ms)</button></th></tr>|

    refute html =~ ~s(value="t">)

    assert {:error, [{[:cells, "t", :slots, "rows", :fields, "columns" | _], _}]} =
             Macaw.Surface.validate(surface.(["host", "hots"]), registry, sources)

    # A column shown twice is a fault at the role, never two copies (#237).
    assert Macaw.Surface.validate(surface.(["host", "v", "host"]), registry, sources) ==
             {:error, [{[:cells, "t", :slots, "rows", :fields, "columns"], {:duplicate, "host"}}]}
  end

  @tag verifies: "table-headers"
  test "a header is the field's label with its unit after it; the sort value stays the field" do
    schema =
      Macaw.Data.Schema.new!(%{
        "host" => %{type: :category, label: "Host <name>"},
        "ms" => %{type: :number, quantity: :duration, label: "Request time", unit: "s"},
        "seen" => %{type: :time}
      })

    html = html(%{"sort" => "ms"}, :live, %{}, %{"rows" => schema})

    assert html =~ ~s(value="host">Host &lt;name&gt;</button></th>)

    assert html =~
             ~s|<th scope="col" aria-sort="ascending"><button type="button" phx-click="mw-event" phx-value-mw="{&quot;instance&quot;:&quot;t1&quot;,&quot;name&quot;:&quot;sort&quot;,&quot;value&quot;:{&quot;order&quot;:&quot;desc&quot;,&quot;sort&quot;:&quot;ms&quot;}}" value="ms">Request time (s)</button></th>|

    assert html =~ ~s(value="seen">seen</button></th>)

    # A unit is headed by its display symbol, annotations kept, not its UCUM code (#252).
    units =
      Macaw.Data.Schema.new!(%{
        "t" => %{type: :number, label: "Temperature", unit: "Cel"},
        "f" => %{type: :number, label: "Temperature", unit: "[degF]"},
        "wind" => %{type: :number, label: "Wind", unit: "[mi_i]/h"},
        "lag" => %{type: :number, label: "Lag", unit: "us"},
        "pm" => %{type: :number, label: "PM2.5", unit: "ug/m3"},
        "rate" => %{type: :number, label: "Request rate", unit: "{request}/s"}
      })

    columns = %{"rows" => %{"columns" => ["t", "f", "wind", "lag", "pm", "rate"]}}
    heads = html(%{}, :live, columns, %{"rows" => units})

    for {field, head} <- [
          {"t", "Temperature (°C)"},
          {"f", "Temperature (°F)"},
          {"wind", "Wind (mi/h)"},
          {"lag", "Lag (µs)"},
          {"pm", "PM2.5 (µg/m³)"},
          {"rate", "Request rate (request/s)"}
        ],
        do: assert(heads =~ ~s(value="#{field}">#{head}</button>), "#{field}: #{heads}")

    # No schema for the slot: every header is its field.
    plain = html(%{}, :live)
    for f <- ["host", "ms", "seen"], do: assert(plain =~ ~s(value="#{f}">#{f}</button>))
  end

  @tag verifies: "table-stylesheet"
  test "the stylesheet styles what the table emits, in the theme's colors only, at its address" do
    css = Table.stylesheet()
    assert Table.stylesheet_path() == Macaw.Component.Stylesheet.path(css)

    for selector <- [
          ".mw-table{",
          ".mw-table caption",
          ".mw-table th,",
          ".mw-table td{",
          ".mw-table th button",
          # A header with a link where it has no socket (spec/03 §3.3), and its sorted mark.
          ".mw-table th a{",
          ~s(.mw-table th[aria-sort="ascending"] a::after),
          ~s(.mw-table th[aria-sort="descending"] a::after),
          ".mw-table th a:focus-visible",
          ~s(.mw-table th[aria-sort="ascending"]),
          ~s(.mw-table th[aria-sort="descending"]),
          ".mw-table td button"
        ],
        do: assert(css =~ selector, "no rule for #{selector}")

    refute css =~ "url("
    refute css =~ "@import"

    for [_, property, value] <-
          Regex.scan(~r/([a-z-]*color|border[a-z-]*|outline):([^;}]+)[;}]/, css),
        value =~ ~r/#[0-9a-f]{3,6}|rgb|hsl/i,
        do:
          assert(
            value =~ ~r/var\(--mw-[a-z-]+,#[0-9a-f]+\)/,
            "#{property}:#{value} is not a theme property"
          )
  end

  @tag verifies: "table-markup"
  test "an identity gives select buttons and stable ids; a non-live state draws its notice" do
    with_identity = html(%{"identity" => "host"})
    assert with_identity =~ ~s(<tr id="t1-r-#{Base.url_encode64("b", padding: false)}">)

    assert with_identity =~
             ~s(<button type="button" phx-click="mw-event" phx-value-mw="{&quot;identity&quot;:{&quot;host&quot;:&quot;b&quot;},&quot;instance&quot;:&quot;t1&quot;,&quot;name&quot;:&quot;select&quot;,&quot;value&quot;:&quot;b&quot;}" value="b">Select b</button>)

    assert with_identity == html(%{"identity" => "host"})

    # The identity, and the event's value, are the row's term, which Client.event/3 writes
    # for the wire: a number as a number, a time as its UTC ISO 8601 spelling.
    assert html(%{"identity" => "ms"}) =~
             ~s(phx-value-mw="{&quot;identity&quot;:{&quot;ms&quot;:30},&quot;instance&quot;:&quot;t1&quot;,&quot;name&quot;:&quot;select&quot;,&quot;value&quot;:30}" value="30">Select 30</button>)

    assert html(%{"identity" => "seen"}) =~
             ~s({&quot;identity&quot;:{&quot;seen&quot;:&quot;2026-10-28T10:00:00Z&quot;},&quot;instance&quot;:&quot;t1&quot;,&quot;name&quot;:&quot;select&quot;,&quot;value&quot;:&quot;2026-10-28T10:00:00Z&quot;})

    refute html(%{}) =~ "&quot;select&quot;"

    assert html(%{}, :loading) =~ ~s(data-mw-drawn="loading")
    refute html(%{}, :loading) =~ "<table"
    capped = html(%{}, :capped)
    assert capped =~ ~s(data-mw-drawn="capped") and capped =~ "<table"
  end

  @tag verifies: "table-markup"
  test "end to end: a surface of tables over in-memory sources validates and renders in every mode" do
    rows =
      for i <- 1..30,
          do: %{"t" => DateTime.add(@now, i), "v" => i * 1.0, "host" => "h#{rem(i, 4)}"}

    sources = %{
      "lat" => {%Macaw.Test.Rows{rows: rows}, nil},
      "none" => {%Macaw.Test.Rows{rows: []}, nil}
    }

    {:ok, surface} =
      Macaw.Surface.new(
        name: "hosts",
        title: "Hosts",
        cells: %{
          "all" => %{
            component: "macaw.table",
            settings: %{"caption" => "All", "sort" => "v", "order" => "desc"},
            place: %{x: 0, y: 0, w: 8, h: 4},
            slots: %{"rows" => %{source: "lat"}}
          },
          "empty" => %{
            component: "macaw.table",
            place: %{x: 8, y: 0, w: 4, h: 4},
            slots: %{"rows" => %{source: "none"}}
          }
        }
      )

    {:ok, validated} =
      Macaw.Surface.validate(surface, Macaw.Registry.new!([Macaw.Builtin]), sources)

    for mode <- Macaw.Component.Mode.all() do
      html =
        validated
        |> Macaw.Surface.render(sources: sources, now: @now, ceiling: 1_000, mode: mode)
        |> Phoenix.HTML.safe_to_string()

      assert html =~ ~s(<h2 class="mw-surface-title">Hosts</h2>)
      assert html =~ ~s(id="hosts-all"><table class="mw-table"><caption>All</caption>)
      # Every row, but in :live a range of them, the gaps counting the rest (#440).
      gaps = for [_, n] <- Regex.scan(~r/data-mw-gap="(\d+)"/, html), do: String.to_integer(n)
      drawn = length(Regex.scan(~r/<tr>/, html)) - 1

      if mode == :live,
        do: assert(length(gaps) == 2 and drawn < 30 and drawn + Enum.sum(gaps) == 30),
        else: assert(gaps == [] and drawn == 30)

      assert html =~ ~s(id="hosts-empty"><p class="mw-drawn mw-drawn-no-data")
      refute html =~ "style="
    end
  end

  defp order(html),
    do:
      for(
        [_, host] <-
          Regex.scan(~r/<tr[^>]*><td>(?:<button[^>]*>[^<]*<\/button> )?([a-c])<\/td>/, html),
        do: host
      )
end
