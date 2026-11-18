defmodule Macaw.TableKeyedTest do
  # The table answers its rows as keyed parts whose flattened HTML is the table's bytes
  # in every mode (spec/05 §6.1, #434, #438).
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Macaw.Builtin.Table
  alias Macaw.Builtin.Table.Rows
  alias Macaw.Data.Delivery
  alias Macaw.Test.{KeyedPlacement, Renders, TableReference}

  @types %{"host" => :category, "ms" => :number, "seen" => :time}
  @fields ["host", "ms", "seen"]
  @t0 ~U[2026-10-28 12:00:00Z]

  # The table's render and the reference's, from the same assigns.
  defp html(module, opts),
    do: module.render(:content, Renders.assigns(Table, opts)) |> to_binary()

  defp to_binary(safe), do: safe |> Phoenix.HTML.Safe.to_iodata() |> IO.iodata_to_binary()

  # -- generated deliveries ------------------------------------------------------------

  # Hosts from a small set, so identities repeat, with text that needs escaping.
  defp host,
    do: one_of([constant(nil), member_of(["a", "b", "c", ~s(<x & "y">), "ünï ☃", "a b/c"])])

  defp ms, do: one_of([constant(nil), integer(-5..5), float(min: -10.0, max: 10.0)])

  defp seen,
    do:
      one_of([constant(nil), map(integer(0..20), &DateTime.add(@t0, &1 * 100_001, :microsecond))])

  defp rows,
    do: list_of(fixed_map(%{"host" => host(), "ms" => ms(), "seen" => seen()}), max_length: 25)

  defp delivery(rows, form, ordered, capped) do
    served = [ordered: ordered, capped: capped]

    case form do
      :maps -> Delivery.new!(rows, types: @types, served: served)
      :packed -> Delivery.new!(Macaw.Data.Table.from!(rows, types: @types), served: served)
    end
  end

  defp field, do: member_of(["" | @fields] ++ ["nope"])

  defp options do
    gen all(
          rows <- rows(),
          form <- member_of([:maps, :packed]),
          ordered <- member_of([nil, :source, :runtime, :sample]),
          capped <- boolean(),
          identity <- field(),
          sort <- field(),
          order <- member_of(["asc", "desc"]),
          caption <- member_of(["Table", ~s(Hosts <&> "q")]),
          mode <- member_of([:live, :socketless, :neutral, :print]),
          drawn <- member_of([:live, :capped, :stale]),
          columns <- one_of([constant(nil), list_of(member_of(@fields), min_length: 1)]),
          linked <- boolean(),
          picked <- one_of([constant(nil), host()])
        ) do
      settings = %{
        "identity" => identity,
        "sort" => sort,
        "order" => order,
        "caption" => caption
      }

      [
        settings: settings,
        drawn: drawn,
        mode: mode,
        deliveries: %{"rows" => delivery(rows, form, ordered, capped)}
      ] ++
        if(columns, do: [bindings: %{"rows" => %{"columns" => columns}}], else: []) ++
        if(linked and mode == :socketless, do: [link: &"/sorted?e=#{inspect(&1)}"], else: []) ++
        if(picked, do: [selection: [%{fields: ["host"], value: picked}]], else: [])
    end
  end

  @tag verifies: "table-keyed-rows"
  property "the keyed parts flatten to the table's render before them, in every mode" do
    check all(opts <- options(), max_runs: 400) do
      assert html(Table, opts) == html(TableReference, opts)
    end
  end

  @tag verifies: "table-keyed-rows"
  property "every row's key is unique: its identity's spelling, else its position" do
    check all(opts <- options()) do
      opts = Keyword.merge(opts, drawn: :live)

      # Every generated delivery packs, so every render is keyed parts.
      assert %Rows{rows: rows} = Table.render(:content, Renders.assigns(Table, opts))
      keys = Enum.map(rows, &elem(&1, 0))
      assert length(Enum.uniq(keys)) == length(keys)
      identity = opts[:settings]["identity"]
      size = size(opts)

      # The first row drawn with an identity is keyed by its spelling; any other by its
      # position in the delivery.
      Enum.reduce(rows, MapSet.new(), fn {key, markup}, seen ->
        spelled = markup |> IO.iodata_to_binary() |> id(identity)

        if spelled != nil and not MapSet.member?(seen, spelled) do
          assert key == spelled
          MapSet.put(seen, spelled)
        else
          assert is_integer(key) and key in 0..(size - 1)//1
          seen
        end
      end)
    end
  end

  defp size(opts) do
    {:ok, table} = Delivery.table(opts[:deliveries]["rows"])
    Macaw.Data.Table.size(table)
  end

  # The identity a row's id spells, decoded from its base64url, or nil for a row with none.
  defp id(html, identity) when identity in @fields do
    case Regex.run(~r/^<tr id="t1-r-([^"]*)"/, html) do
      [_, encoded] -> Base.url_decode64!(encoded, padding: false)
      nil -> nil
    end
  end

  defp id(_html, _identity), do: nil

  @tag verifies: "table-keyed-rows"
  test "the 1,000 rows are keyed by their identity, the same keys in every mode" do
    keys =
      for mode <- [:live, :socketless, :neutral, :print] do
        %Rows{rows: rows} =
          Table.render(:content, Renders.assigns(Table, Renders.thousand(mode: mode)))

        Enum.map(rows, &elem(&1, 0))
      end

    assert [hosts | _] = keys
    assert Enum.uniq(keys) == [hosts]
    assert Enum.sort(hosts) == Enum.sort(Enum.map(Renders.thousand_rows(), & &1["host"]))
  end

  @tag verifies: "table-keyed-rows"
  test "with no identity field, rows are keyed by their position in the delivery" do
    opts = Renders.thousand(settings: %{"sort" => "ms", "order" => "desc"})
    %Rows{rows: rows} = Table.render(:content, Renders.assigns(Table, opts))

    assert Enum.sort(Enum.map(rows, &elem(&1, 0))) == Enum.to_list(0..999)
  end

  @tag verifies: "table-keyed-rows"
  test "a capped or stale table's notice opens the head; rows that don't pack draw no data" do
    for drawn <- [:capped, :stale] do
      %Rows{head: head} =
        Table.render(:content, Renders.assigns(Table, Renders.thousand(drawn: drawn)))

      assert IO.iodata_to_binary(head) =~ ~r/^<[^>]*data-mw-drawn="#{drawn}"/
    end

    bad = Delivery.new!([{1, 2}])

    assert {:safe, _} =
             Table.render(:content, Renders.assigns(Table, deliveries: %{"rows" => bad}))
  end

  # -- placed keyed, as macaw_live places them ------------------------------------------

  defp thousand(rows),
    do: Renders.thousand(mode: :live, deliveries: %{"rows" => Delivery.new!(rows, types: @types)})

  defp keyed(rows), do: Table.render(:content, Renders.assigns(Table, thousand(rows)))

  defp rows_sent(diff),
    do: diff |> KeyedPlacement.sent() |> Enum.count(&String.starts_with?(&1, "<tr"))

  @tag verifies: "table-keyed-rows"
  test "placed keyed, a one-row change and an append each send that row alone" do
    rows = Renders.thousand_rows()
    {first, placed} = KeyedPlacement.render(keyed(rows), nil)
    assert rows_sent(first) == 1000

    changed = List.update_at(rows, 499, &%{&1 | "seen" => ~U[2020-01-01 00:00:00Z]})
    {diff, _} = KeyedPlacement.render(keyed(changed), placed)
    assert rows_sent(diff) == 1
    assert Enum.any?(KeyedPlacement.sent(diff), &(&1 =~ "2020-01-01T00:00:00Z"))

    appended = rows ++ [%{"host" => "h1001", "ms" => 125.0, "seen" => @t0}]
    {diff, _} = KeyedPlacement.render(keyed(appended), placed)
    assert rows_sent(diff) == 1
    assert Enum.any?(KeyedPlacement.sent(diff), &(&1 =~ "h1001"))

    # A re-sort moves rows; it draws none of them again.
    {diff, _} =
      Renders.thousand(mode: :live, settings: %{"identity" => "host", "sort" => "seen"})
      |> then(&Table.render(:content, Renders.assigns(Table, &1)))
      |> KeyedPlacement.render(placed)

    assert rows_sent(diff) == 0
  end
end
