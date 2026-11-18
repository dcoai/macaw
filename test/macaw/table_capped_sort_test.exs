defmodule Macaw.TableCappedSortTest do
  # A capped table's rows are put in its order once, at fetch, and never sorted again by a
  # render (spec/05 §6.1, #410): a source that stopped short serves its rows in the slot's
  # order or finishing orders them as a sample, and the table draws them in that order.
  # Not async: counts of calls and reductions want no other test loading code.
  use ExUnit.Case, async: false

  alias Macaw.{Registry, Surface}
  alias Macaw.Builtin.Table
  alias Macaw.Data.Delivery
  alias Macaw.Test.{Calls, Renders, Rows, Work}

  @now ~U[2026-11-18 12:00:00Z]
  @registry Registry.new!([Macaw.Builtin])

  # 1,000 rows whose v is a permutation with gaps, so every order is told apart.
  @rows for i <- 0..999,
            do: %{
              "t" => DateTime.add(@now, -i, :second),
              "v" => if(rem(i, 13) == 0, do: nil, else: rem(i * 389, 1000) * 1.0),
              "host" => "h#{i}"
            }

  # A source that stops short of its window, ordering or not: every delivery is capped.
  defp fetched(supports, order) do
    sources = %{"lat" => {%Rows{rows: @rows, supports: supports, mode: :capped}, nil}}

    # Sixteen rows of the grid tall, so its budget draws 128 rows.
    cell = %{
      component: "macaw.table",
      source: "lat",
      place: %{x: 0, y: 0, w: 12, h: 16},
      settings: %{"sort" => "v", "order" => order, "identity" => "host"}
    }

    {:ok, s} = Surface.new(name: "ops", cells: [cell])
    {:ok, v} = Surface.validate(s, @registry, sources)
    env = [sources: sources, now: @now, ceiling: 1_000, mode: :live]
    {v, Surface.fetch(v, env), env}
  end

  defp with_served(fetched, facts) do
    update_in(fetched, ["table_lat", :deliveries, "rows"], fn delivery ->
      %{delivery | served: Map.merge(delivery.served, Map.new(facts))}
    end)
  end

  defp html(v, fetched, env),
    do: v |> Surface.render(fetched, env) |> Phoenix.HTML.safe_to_string()

  @tag verifies: "table-capped-sort-once"
  test "two renders of one capped fetch sort nothing, drawing the bytes sorting draws" do
    for supports <- [[:order, :budget], [:budget], []], order <- ["desc", "asc"] do
      {v, fetched, env} = fetched(supports, order)
      %{"table_lat" => %{deliveries: %{"rows" => delivery}}} = fetched
      assert delivery.served.capped, inspect(supports)
      assert delivery.served.ordered in [:source, :sample], inspect(supports)

      # Two renders sort no more than two of the same rows not capped, which the table
      # draws in their order: the rest of the render's sorts are the surface's own.
      whole = with_served(fetched, capped: false)
      twice = fn fetched -> {html(v, fetched, env), html(v, fetched, env)} end
      {{a, b}, sorts} = Calls.count({Enum, :sort_by, :_}, fn -> twice.(fetched) end)
      {{^a, ^a}, whole_sorts} = Calls.count({Enum, :sort_by, :_}, fn -> twice.(whole) end)

      assert sorts == whole_sorts,
             "#{inspect(supports)} #{order}: two renders sorted #{sorts - whole_sorts} times"

      assert a == b

      # The bytes are those of the same rows sorted again: the delivery marked in no order,
      # which the table sorts.
      assert html(v, with_served(fetched, ordered: nil), env) == a, "#{inspect(supports)}"
    end
  end

  @tag verifies: "table-capped-sort-once"
  test "two renders of one capped fetch of 128 rows cost what drawing them in order costs" do
    {v, fetched, env} = fetched([:budget], "desc")
    twice = fn -> {html(v, fetched, env), html(v, fetched, env)} end

    {work, _html} = Work.reductions(twice)
    # Measured 2026-11-18: 92,536 reductions sorting the rows on each render, 87,524
    # drawing them in the order fetching put them in; the bound is about 1.03 times it,
    # under the cost of sorting.
    assert work <= 90_000, "two renders of one capped fetch cost #{work} reductions"
  end

  @tag verifies: "table-capped-sort-once"
  test "a capped delivery in its order draws with no sort, and one in no order is still sorted" do
    fetched = Renders.thousand_fetched(true, mode: :live)
    %Delivery{} = ordered = fetched[:deliveries]["rows"]
    capped = %{ordered | served: %{ordered.served | capped: true}}
    loose = %{capped | served: %{capped.served | ordered: nil}}

    sorts = fn delivery ->
      assigns = Renders.assigns(Table, Keyword.put(fetched, :deliveries, %{"rows" => delivery}))

      run = fn ->
        Table.render(:content, assigns) |> Phoenix.HTML.Safe.to_iodata() |> IO.iodata_to_binary()
      end

      Calls.count({Enum, :sort_by, :_}, run)
    end

    assert {html, 0} = sorts.(ordered)
    assert {^html, 0} = sorts.(capped)
    assert {^html, 1} = sorts.(loose)
  end
end
