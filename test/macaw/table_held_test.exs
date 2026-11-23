defmodule Macaw.TableHeldTest do
  # The table takes the rows its runtime holds (spec/05 §6.1, #465): a row whose `{scope,
  # version}` is in macaw_component's `held` assign takes the held markup without being
  # drawn, and the render's bytes are the same as with `held: nil`.
  # Not async: the cost guard counts reductions where no other test loads code.
  use ExUnit.Case, async: false
  use ExUnitProperties

  alias Macaw.Builtin.Table
  alias Macaw.Builtin.Table.Rows
  alias Macaw.Data.Delivery
  alias Macaw.Test.{Renders, Work}

  @types %{"host" => :category, "ms" => :number, "seen" => :time}
  @fields ["host", "ms", "seen"]
  @t0 ~U[2026-10-28 12:00:00Z]

  # Markup a render shows only by taking an entry it must ignore.
  @wrong "<tr data-held=\"wrong\"></tr>"

  defp host,
    do: one_of([constant(nil), member_of(["a", "b", "c", ~s(<x & "y">), "ünï ☃", "a b/c"])])

  defp ms, do: one_of([constant(nil), integer(-5..5), float(min: -10.0, max: 10.0)])

  defp seen,
    do:
      one_of([constant(nil), map(integer(0..20), &DateTime.add(@t0, &1 * 100_001, :microsecond))])

  defp row, do: fixed_map(%{"host" => host(), "ms" => ms(), "seen" => seen()})

  defp settings do
    fixed_map(%{
      "identity" => member_of(["", "host", "ms", "nope"]),
      "sort" => member_of(["" | @fields]),
      "order" => member_of(["asc", "desc"]),
      "first" => integer(-5..40),
      "remove" => member_of(["", "Remove"])
    })
  end

  # The options of one render: the delivery's rows, as maps or packed, a chunk of no
  # version or not, the settings, the mode, a height that draws a range or every row, the
  # columns, and a selection.
  defp options do
    gen all(
          rows <- list_of(row(), max_length: 40),
          form <- member_of([:maps, :packed, :pending]),
          mode <- member_of([:live, :socketless, :neutral, :print]),
          height <- member_of([320, 32 * 50]),
          columns <- one_of([constant(nil), list_of(member_of(@fields), min_length: 1)]),
          picked <- one_of([constant(nil), host()])
        ) do
      [
        mode: mode,
        size: {600, height},
        deliveries: %{"rows" => delivery(rows, form)}
      ] ++
        if(columns, do: [bindings: %{"rows" => %{"columns" => columns}}], else: []) ++
        if(picked, do: [selection: [%{fields: ["host"], value: picked}]], else: [])
    end
  end

  defp delivery(rows, :maps), do: Delivery.new!(rows, types: @types)
  defp delivery(rows, :packed), do: Delivery.new!(Macaw.Data.Table.from!(rows, types: @types))

  # A table whose chunks' digests are pending: no row has a version (`Chunk.version/1`).
  defp delivery(rows, :pending) do
    table = Macaw.Data.Table.from!(rows, types: @types)

    chunks =
      for {chunk, first, count} <- table.chunks, do: {%{chunk | digest: :pending}, first, count}

    Delivery.new!(%{table | chunks: chunks})
  end

  defp render(opts, settings, held) do
    assigns = Renders.assigns(Table, Keyword.put(opts, :settings, settings))
    Table.render(:content, %{assigns | held: held})
  end

  defp bytes(render), do: render |> Phoenix.HTML.Safe.to_iodata() |> IO.iodata_to_binary()

  # What a runtime holds after placing `rows`: each versioned row's markup as one binary,
  # those `mask` keeps, by the render's scope; and beside them entries the table must
  # ignore, each holding markup that shows if taken: every version under another scope
  # (the instance, the columns), and the scope with no version.
  defp held(%Rows{scope: scope, rows: rows}, mask) do
    versioned = for {_key, version, markup} <- rows, version != nil, do: {version, markup}

    kept =
      for {{version, markup}, keep} <- Enum.zip(versioned, Stream.cycle(mask)),
          keep,
          do: {version, markup}

    {instance, events, columns, identity, remove} = scope

    others = [
      {"other", events, columns, identity, remove},
      {instance, events, ["nope"], identity, remove}
    ]

    Map.new(kept, fn {version, markup} -> {{scope, version}, IO.iodata_to_binary(markup)} end)
    |> Map.merge(Map.new(for o <- others, {v, _} <- versioned, do: {{o, v}, @wrong}))
    |> Map.put({scope, nil}, @wrong)
  end

  @tag verifies: "table-held-rows"
  property "a render given held rows answers the bytes it draws with held: nil" do
    check all(
            opts <- options(),
            # The render whose rows the runtime placed, and the one it renders now: a sort,
            # a scroll, a selection or nothing changed between them.
            placed <- settings(),
            now <- settings(),
            mask <- list_of(boolean(), min_length: 1, max_length: 4),
            max_runs: 300
          ) do
      now = Map.put(now, "identity", placed["identity"])

      case {render(opts, placed, nil), render(opts, now, nil)} do
        {%Rows{} = before, %Rows{} = drawn} ->
          held = held(before, mask)
          taken = render(opts, now, held)

          assert bytes(taken) == bytes(drawn)
          refute bytes(taken) =~ "data-held"

          # The same keys and versions, in the same order; each row held by its scope and
          # version takes the held binary, and is not drawn.
          assert Enum.map(taken.rows, &Tuple.delete_at(&1, 2)) ==
                   Enum.map(drawn.rows, &Tuple.delete_at(&1, 2))

          for {_key, version, markup} <- taken.rows do
            case version && Map.fetch(held, {taken.scope, version}) do
              {:ok, binary} -> assert markup === binary
              _drawn -> refute is_binary(markup)
            end
          end

        {_before, drawn} ->
          # No keyed parts (no data): nothing held is read.
          assert bytes(render(opts, now, %{{:any, nil} => @wrong})) == bytes(drawn)
      end
    end
  end

  @tag verifies: "table-held-rows"
  test "rows of a chunk with no version are drawn, never taken from held" do
    opts = [
      mode: :live,
      size: {600, 32 * 50},
      deliveries: %{"rows" => delivery([%{"host" => "a", "ms" => 1, "seen" => nil}], :pending)}
    ]

    settings = %{"identity" => "host"}
    %Rows{rows: [{"a", nil, _}], scope: scope} = drawn = render(opts, settings, nil)
    taken = render(opts, settings, %{{scope, nil} => @wrong})
    assert bytes(taken) == bytes(drawn)
  end

  @tag verifies: "table-held-rows"
  test "a 1,000-row table with every row held costs under a fifth of drawing them" do
    # Packed, as a delivery is at fetch (#381), so the count is the render's own.
    table = Macaw.Data.Table.from!(Renders.thousand_rows(), types: @types)

    opts =
      Renders.thousand(
        settings: %{"identity" => "host"},
        deliveries: %{"rows" => Delivery.new!(table)}
      )

    assigns = Renders.assigns(Table, opts)
    %Rows{} = drawn = Table.render(:content, assigns)
    held = held(drawn, [true])
    held_assigns = %{assigns | held: held}

    {nothing, _} = Work.reductions(fn -> Table.render(:content, assigns) end)
    {all, _} = Work.reductions(fn -> Table.render(:content, held_assigns) end)

    assert bytes(Table.render(:content, held_assigns)) == bytes(drawn)
    assert all * 5 < nothing, "held #{all} reductions, drawn #{nothing}"
  end
end
