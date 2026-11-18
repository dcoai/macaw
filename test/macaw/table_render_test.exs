defmodule Macaw.TableRenderTest do
  # The table's rows cost the row's own work, and render the same bytes (spec/05 §6.1,
  # #382). Not async: a count of reductions wants no other test loading or purging code.
  use ExUnit.Case, async: false

  alias Macaw.Builtin.Table
  alias Macaw.Test.{Renders, Work}

  @tag verifies: "table-render-bytes"
  test "the table renders the bytes each row built whole did, over the pinned corpus" do
    pinned = Renders.pinned()
    now = Renders.digests()

    assert Enum.map(now, &elem(&1, 0)) == Enum.map(pinned, &elem(&1, 0))

    differ = for {{name, a}, {name, b}} <- Enum.zip(pinned, now), a != b, do: name
    assert differ == [], "#{length(differ)} renders differ: #{inspect(Enum.take(differ, 10))}"
  end

  @tag verifies: "table-render-bytes"
  test "each of 1,000 rows' select payload decodes to its row's event" do
    html = Renders.render(Table, Renders.thousand(mode: :live))

    payloads =
      for [_, mw] <-
            Regex.scan(
              ~r/<tr id="[^"]+"><td><button type="button"[^>]*?phx-value-mw="([^"]*)"/,
              html
            ),
          do: mw |> unescape() |> JSON.decode!()

    hosts = Enum.map(sorted_rows(), & &1["host"])
    assert length(payloads) == 1000

    for {payload, host} <- Enum.zip(payloads, hosts) do
      assert payload == %{
               "instance" => "t1",
               "name" => "select",
               "value" => host,
               "identity" => %{"host" => host}
             }
    end
  end

  # The 1,000 rows in the order the table sorts them: `ms` descending, nil last.
  defp sorted_rows do
    {present, missing} = Enum.split_with(Renders.thousand_rows(), &(&1["ms"] != nil))
    Enum.sort_by(present, & &1["ms"], :desc) ++ missing
  end

  defp unescape(text) do
    text
    |> String.replace("&quot;", ~s("))
    |> String.replace("&#39;", "'")
    |> String.replace("&lt;", "<")
    |> String.replace("&gt;", ">")
    |> String.replace("&amp;", "&")
  end

  @tag verifies: "table-render-cost"
  test "rendering a 1,000-row table costs bounded reductions and heap words" do
    assigns = Renders.assigns(Table, Renders.thousand(mode: :live))
    run = fn -> Table.render(:content, assigns) |> Phoenix.HTML.Safe.to_iodata() end

    {reductions, _} = Work.reductions(run)
    {words, _} = Work.words(run)

    # Measured 2026-11-18: 400,857 reductions and 538,736 words, where building each row's
    # event whole cost 703,914 and 909,951 (#382); each bound is about 1.15 times it.
    assert reductions <= 460_000, "1,000 rows cost #{reductions} reductions"
    assert words <= 620_000, "1,000 rows allocated #{words} words"
  end

  @tag verifies: "table-selection-cost"
  test "drawing a selection over 1,000 rows reads its column once and costs each row its match" do
    selection = [%{fields: ["host"], value: "h500"}]
    plain = Renders.assigns(Table, Renders.thousand(mode: :live))
    picked = Renders.assigns(Table, Renders.thousand(mode: :live, selection: selection))

    run = fn assigns ->
      fn -> Table.render(:content, assigns) |> Phoenix.HTML.Safe.to_iodata() end
    end

    {none, _} = Work.reductions(run.(plain))
    {some, _} = Work.reductions(run.(picked))
    {words, _} = Work.words(run.(picked))

    html = Renders.render(Table, Renders.thousand(mode: :live, selection: selection))
    assert length(Regex.scan(~r/<tr [^>]*class="mw-selected" aria-current="true">/, html)) == 1
    assert length(Regex.scan(~r/<tr [^>]*class="mw-muted">/, html)) == 999

    # Measured 2026-11-18: 403,503 reductions with nothing selected and 433,561 with a
    # selection, 30 a row, and 526,382 words: the selection costs its one column's read and
    # each row's match on a map of its one field, never a row built whole. Each bound is
    # about 1.15 times it.
    assert some - none <= 35_000,
           "a selection over 1,000 rows cost #{some - none} more reductions"

    assert some <= 500_000, "1,000 selected rows cost #{some} reductions"
    assert words <= 610_000, "1,000 selected rows allocated #{words} words"
  end
end
