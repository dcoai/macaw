# 5. The built-in table

The table is one of `macaw`'s built-in components, registered as `"macaw.table"` in the
package `Macaw.Builtin` beside the feed, the meter, the record, the stat and the status
grid. This chapter covers its settings, its markup, how it sorts and
selects, its row budget, and what it draws when data is missing. It's also a worked
example of the component contract you'll implement in chapter 6.

**What you'll learn:**

- the table's parameters and declarations, read through `Macaw.Component`;
- captions, sorting, order and row identity;
- choosing columns with the `columns` role, and headers from the schema;
- how cell values are written as text;
- the table's row budget;
- notices for capped, empty and failing data;
- the table's stylesheet, and what it leaves to you.

## Reading a component's contract

Every component describes itself, and the dispatch functions in `Macaw.Component` read
those descriptions without rendering anything. That's how you find out what a component
takes:

```elixir
alias Macaw.Builtin.Table

{:ok, info} = Macaw.Component.info(Table)
{info.name, info.kinds}
#=> {"macaw.table", [:content]}

{:ok, parameters} = Macaw.Component.parameters(Table)
Map.new(parameters, fn {name, parameter} -> {name, Map.get(parameter, :default)} end)
#=> %{"caption" => "Table", "first" => 0, "identity" => "", "order" => "asc", "remove" => "", "sort" => ""}

{:ok, declarations} = Macaw.Component.declarations(Table, %{})
{Map.keys(declarations.slots), declarations.events, declarations.writes, declarations.reading}
#=> {["rows"], ["sort", "select", "range", "remove"], %{"selection" => :identity}, :scan}

columns = declarations.slots["rows"].requires["columns"]
{columns.many, columns.optional}
#=> {true, true}
```

| Parameter | Type | Default | Meaning |
|---|---|---|---|
| `caption` | text | `"Table"` | the table's accessible name, its `<caption>` |
| `identity` | text | `""` | the field naming each row; `""` for rows that can't be selected |
| `sort` | text, bindable | `""` | the field rows are sorted by; `""` keeps the delivered order |
| `order` | `"asc"` or `"desc"`, bindable | `"asc"` | the sort direction |
| `first` | number, bindable | `0` | the first row a live table's range shows |

Its declarations say it has one slot, `rows`, of whole rows, with one role, `columns`:
the fields shown, in order, of any type, many of them, and optional, so any source binds
and, left unbound, every field shows. It emits `sort` and `select` events; it writes the
standard `selection` state as an identity; it observes `:activate` and `:select`; and
its reading load is `:scan`. Its `sort` event is wired by default: each table cell gets
its own `sort` and `order` state, which a click sets through `Macaw.State` (chapter 4,
"State"), so a table written in one line sorts. Its `range` event is wired the same way,
to a `first` state: in `:live` a table draws only a range of its rows, the ones its height
shows and half as many again on each side, from its `first` row, and a scroll in the
browser moves it. Every other mode draws every row, and a live table whose rows fit its
range draws them all. Moving the range never asks the source again, since the request
reads only `sort` and `order`.

## A source with some texture

To see sorting, gaps and formatting, here's a source of incidents with times, a missing
value and a position:

```elixir
defmodule MyApp.Incidents do
  @moduledoc "Recent incidents, with gaps and positions."
  @behaviour Macaw.Data.Source

  alias Macaw.Data.{Delivery, Schema}
  alias Macaw.Data.Source.Description

  defstruct []

  @schema Schema.new!(%{
            "id" => %{type: :text, identity: true},
            "opened" => %{type: :time},
            "minutes" => %{type: :number, unit: "min", quantity: :duration},
            "site" => %{type: :point}
          })

  @rows [
    %{"id" => "INC-7", "opened" => ~U[2026-10-29 09:15:00Z], "minutes" => 42, "site" => {2.35, 48.86}},
    %{"id" => "INC-8", "opened" => ~U[2026-10-29 10:02:00Z], "minutes" => nil, "site" => {-0.13, 51.51}},
    %{"id" => "INC-9 & co", "opened" => ~U[2026-10-29 11:40:00Z], "minutes" => 7, "site" => nil}
  ]

  @impl true
  def describe(%__MODULE__{}, _context), do: Description.new(schema: @schema)

  @impl true
  def fetch(%__MODULE__{}, _request),
    do: Delivery.new(@rows, schema: Schema.version(@schema))
end
```

A helper renders one table cell with given settings, so each example below is one line:

```elixir
registry = Macaw.Registry.new!([Macaw.Builtin])
sources = %{"incidents" => {%MyApp.Incidents{}, nil}}
now = ~U[2026-10-29 12:00:00Z]

render = fn settings, h ->
  {:ok, surface} =
    Macaw.Surface.new(
      name: "ops",
      cells: %{
        "incidents" => %{
          component: "macaw.table",
          settings: settings,
          place: %{x: 0, y: 0, w: 12, h: h},
          slots: %{"rows" => %{source: "incidents"}}
        }
      }
    )

  {:ok, validated} = Macaw.Surface.validate(surface, registry, sources)

  validated
  |> Macaw.Surface.render(sources: sources, now: now, ceiling: 1_000)
  |> Phoenix.HTML.safe_to_string()
end

IO.puts(render.(%{"caption" => "Incidents", "sort" => "minutes", "order" => "desc", "identity" => "id"}, 3))
```

## Markup, sorting and selection

That renders (indented for reading, each button's event payload shortened to `…`):

```html
<table class="mw-table">
  <caption>Incidents</caption>
  <thead><tr>
    <th scope="col"><button type="button" phx-click="mw-event" phx-value-mw="…" value="id">id</button></th>
    <th scope="col" aria-sort="descending"><button type="button" phx-click="mw-event" phx-value-mw="…" value="minutes">minutes (min)</button></th>
    <th scope="col"><button type="button" phx-click="mw-event" phx-value-mw="…" value="opened">opened</button></th>
    <th scope="col"><button type="button" phx-click="mw-event" phx-value-mw="…" value="site">site</button></th>
  </tr></thead>
  <tbody>
    <tr id="ops-incidents-r-SU5DLTc">
      <td><button type="button" phx-click="mw-event" phx-value-mw="…" value="INC-7">Select INC-7</button> INC-7</td>
      <td>42</td><td>2026-10-29T09:15:00Z</td><td>2.35, 48.86</td>
    </tr>
    <tr id="ops-incidents-r-SU5DLTkgJiBjbw">
      <td><button type="button" phx-click="mw-event" phx-value-mw="…" value="INC-9 &amp; co">Select INC-9 &amp; co</button> INC-9 &amp; co</td>
      <td>7</td><td>2026-10-29T11:40:00Z</td><td></td>
    </tr>
    <tr id="ops-incidents-r-SU5DLTg">
      <td><button type="button" phx-click="mw-event" phx-value-mw="…" value="INC-8">Select INC-8</button> INC-8</td>
      <td></td><td>2026-10-29T10:02:00Z</td><td>-0.13, 51.51</td>
    </tr>
  </tbody>
</table>
```

What to notice:

- **A real caption and scoped headers.** Every column header is a `<th scope="col">`
  holding a real `<button>`, so sorting is reachable by keyboard and screen reader. The
  sorted column carries `aria-sort`. The header's words come from the schema (below).
- **Sorting puts `nil` last** in either direction, and keeps ties in delivered order.
  Times, dates and numbers sort by value. A `sort` naming no column is ignored.
- **With `identity`,** each row's first cell starts with a "Select" button whose value is
  the row's identity, and the row's id is derived from the identity (base64url-encoded,
  so any value makes a valid id). Ids are stable across renders and unique per instance.
- **Every button carries its event** for a LiveView: `phx-click="mw-event"`, and in
  `phx-value-mw` the event as JSON, the cell's instance, the event's name and its value
  (`{"instance":"ops-incidents","name":"sort","value":"id"}`), a select button's
  with the row's identity (`"identity":{"id":"INC-7"}`). It is macaw_component's
  `Client.event/3`, rendered in `:live` and `:socketless` and left out in `:neutral` and
  `:print`. Chapter 4 shows how a host applies it.
- **Values are written as text:** a `DateTime` in ISO 8601, a point as
  `longitude, latitude`, `nil` as an empty cell, and everything escaped (`&amp;`).

## Columns and headers

**Headers come from the schema.** Each column is headed by its field's `label`, with its
`unit`'s display symbol after it in parentheses (`°C` for `Cel`, and a code with no symbol
as it is), or by the field's name when the schema gives no label: `minutes` above has a
unit and no label, so it reads `minutes (min)`, and chapter 1's `p50` reads
`Median latency (ms)`. The sort button's `value` stays the field's name,
which is what a `sort` setting names. A schema describes meaning, so the words a person
reads belong there, once, for every component that shows the field.

**Choosing columns** is binding the `rows` slot's `columns` role: the fields to show, in
the order given. Unbound, the table shows every field of the delivered rows (in name
order, for rows that are maps):

```elixir
{:ok, chosen} =
  Macaw.Surface.new(
    name: "ops",
    cells: %{
      "incidents" => %{
        component: "macaw.table",
        place: %{x: 0, y: 0, w: 12, h: 3},
        slots: %{"rows" => %{source: "incidents", fields: %{"columns" => ["minutes", "id"]}}}
      }
    }
  )

{:ok, chosen} = Macaw.Surface.validate(chosen, registry, sources)
IO.puts(chosen |> Macaw.Surface.render(sources: sources, now: now, ceiling: 1_000) |> Phoenix.HTML.safe_to_string())
```

```html
<!-- each phx-value-mw shortened to … -->
<table class="mw-table">
  <caption>Table</caption>
  <thead><tr>
    <th scope="col"><button type="button" phx-click="mw-event" phx-value-mw="…" value="minutes">minutes (min)</button></th>
    <th scope="col"><button type="button" phx-click="mw-event" phx-value-mw="…" value="id">id</button></th>
  </tr></thead>
  <tbody>
    <tr><td>42</td><td>INC-7</td></tr>
    <tr><td></td><td>INC-8</td></tr>
    <tr><td>7</td><td>INC-9 &amp; co</td></tr>
  </tbody>
</table>
```

The binding is checked against the source's schema at validation, like any role's
(chapter 6): a field the schema doesn't have is a fault at the binding's `fields`, and
so is a single name where the role takes a list, and a field listed twice:

```elixir
{:ok, typo} =
  Macaw.Surface.build("ops", cells: [{"macaw.table", name: "incidents", source: "incidents", fields: %{"columns" => ["minutes", "owner"]}}])

Macaw.Surface.validate(typo, registry, sources)
#=> {:error, [{[:cells, "incidents", :fields, "columns"], {:missing, "owner"}}]}

{:ok, twice} =
  Macaw.Surface.build("ops", cells: [{"macaw.table", name: "incidents", source: "incidents", fields: %{"columns" => ["minutes", "minutes"]}}])

Macaw.Surface.validate(twice, registry, sources)
#=> {:error, [{[:cells, "incidents", :fields, "columns"], {:duplicate, "minutes"}}]}
```

(That cell uses the `source:` shorthand, chapter 4, so its faults are at the cell's own
`fields`.) The columns shown don't limit sorting or identity: `sort` and `identity` may
name any delivered field, shown or not.

## Budget and notices

The table's row budget is the rows its declared height shows at 32 px a row, times four
for scrolling, at least 10. A host asks it in the context the cell renders in, whose size
is the cell's declared size (chapter 6):

```elixir
at = fn h ->
  size = Macaw.Grid.size(%{x: 0, y: 0, w: 12, h: h}, 1200, 64)
  {:ok, context} = Macaw.Component.Context.new(mode: :socketless, instance: "t", size: size, now: ~U[2026-10-29 12:00:00Z])
  context
end

for h <- [1, 2, 4, 8], do: Macaw.Component.budget(Table, "rows", %{}, at.(h))
#=> [{:ok, 10}, {:ok, 16}, {:ok, 32}, {:ok, 64}]
```

When the delivery was capped by its source, or reduced by anyone, the table draws the
"Showing part of the data" notice **above** its rows; the rows it has are still shown. A
stale delivery does the same with "Out of date".
With a ceiling of 2, two of the three incidents remain:

```elixir
{:ok, capped} =
  Macaw.Surface.new(
    name: "ops",
    cells: %{
      "incidents" => %{
        component: "macaw.table",
        place: %{x: 0, y: 0, w: 12, h: 2},
        slots: %{"rows" => %{source: "incidents"}}
      }
    }
  )

{:ok, capped} = Macaw.Surface.validate(capped, registry, sources)
html = capped |> Macaw.Surface.render(sources: sources, now: now, ceiling: 2) |> Phoenix.HTML.safe_to_string()

{html =~ "Showing part of the data", length(String.split(html, "<tr")) - 2}
#=> {true, 2}
```

A delivery with no rows draws "No data", capped or not, and a failing source "Source
unavailable" (chapter 4). Rows that can't be packed into columns, such as a text value in a column
the delivery's `types:` declares `:number` (chapter 3), also draw "No data".

## The table's stylesheet

The table has one static stylesheet, `Table.stylesheet/0`, served at its content
address, `Table.stylesheet_path/0`, as the layouts' sheets are. It styles the table, its
caption, cells, header and select buttons, striped rows, a visible focus ring, and the
sorted column's mark (an arrow after the header's button, from its `aria-sort`). Every
color is a theme custom property with the default theme's value as its fallback, so the
table follows the theme on the page (chapter 9). It loads and imports nothing:

```elixir
css = Table.stylesheet()
{css =~ "var(--mw-text,", String.starts_with?(Table.stylesheet_path(), "/assets/")}
#=> {true, true}
```

Serve it beside your layout's stylesheet (chapter 1 writes both to files; chapter 10
serves them from Phoenix).

## What the table leaves to you

- **The notices' look.** Its stylesheet covers the table itself. The drawn-state notices
  render classes (`mw-drawn`, `mw-glyph`, `mw-role-…`), which `macaw_component`'s static
  sheet styles (`Macaw.Component.Drawn.stylesheet_url/0`, chapter 10), or style them in
  your stylesheet with the theme's custom properties (chapter 9). Override the table's own
  rules there too, if you want another look.
- **Interaction.** The sort and select buttons emit events a LiveView applies through
  `Macaw.State` (chapter 4, "State"), and the sort is the cell's own state with no
  declarations. With no socket, give the render `links:` and the sort headers become
  links to the sorted view. Set `sort` and `order` in the document to fix them instead.
- **Renaming a column.** A header reads the schema's label; change the words in the
  schema, where every component reads them.

## Pitfalls

- **Sorting by a column that isn't delivered** silently keeps the delivered order.
  Check the field's spelling against the rows.
- **Identity must be a delivered field** too. `"identity" => "id"` with no `id` column
  renders rows without select buttons.
- **Headers that read like field names.** A header is the field's name only when its
  schema has no `label`; give the field one.
- **A sorted table under a tight budget holds the top rows** only when someone can order
  every row before the cut. The table asks for its `sort` order (its `order/2`), and the
  request carries it (chapter 2): a source supporting `:order` serves its first rows in
  it; one supporting neither `:order` nor `:budget` serves every row, and the runtime
  orders them and keeps the head. A source that caps (`:budget`) but can't order cuts
  first, and its delivery says `served.ordered: :sample`: in order, but not the top. Give
  such a source the `:order` capability.
- **A sort naming no field** of the source's schema (a stale binding) draws the cell
  `invalid`, and nothing is fetched.

## Recap

- `"macaw.table"` takes `caption`, `identity`, `sort`, `order` and `first`, and reads whole rows;
  its optional `columns` role chooses and orders the fields shown, checked at validation.
- Its markup is a captioned table with scoped header buttons headed by the schema's
  labels and units, stable row ids and escaped text values.
- Its budget follows its height; capped data shows a notice above the rows; live, it
  draws the range of rows its height shows, from its `first` row.
- Its stylesheet is static, themed by custom properties, and served at its content
  address; the notices' look is `macaw_component`'s sheet or yours.
- Its sort is per-cell state its buttons set, through `Macaw.State` or, with no socket,
  as links.

**Further reading:** [the table](https://github.com/dcoai/macaw/blob/main/spec/05-components.md#components-table) in spec/05.

Next: [chapter 6, Writing components](06-components.md).
