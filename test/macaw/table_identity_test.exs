defmodule Macaw.TableIdentityTest do
  # A table row's identity is encoded once (spec/05 §6.1, #410): macaw_component's
  # `Client.row_scalar/1` writes it for the wire, and the row's select event splices it as
  # both its value and its identity, the bytes `Client.event/3` writes for the term. Not
  # async: a count of calls and reductions wants no other test loading or purging code.
  use ExUnit.Case, async: false

  alias Macaw.Builtin.Table
  alias Macaw.Component.Client
  alias Macaw.Test.{Calls, Renders, Work}

  @settings %{"identity" => "seen", "sort" => "ms", "order" => "desc"}

  # The 1,000 rows fetched in the table's order, named by their time.
  defp assigns(mode),
    do: Renders.assigns(Table, Renders.thousand_fetched(true, mode: mode, settings: @settings))

  defp run(assigns),
    do: fn -> Table.render(:content, assigns) |> Phoenix.HTML.Safe.to_iodata() end

  # The 1,000 rows in the order the table draws them: `ms` descending, nil last.
  defp sorted_rows do
    {present, missing} = Enum.split_with(Renders.thousand_rows(), &(&1["ms"] != nil))
    Enum.sort_by(present, & &1["ms"], :desc) ++ missing
  end

  @tag verifies: "table-identity-once"
  test "each row's time identity is encoded once, and its select attributes are event/3's bytes" do
    assigns = assigns(:live)

    {html, calls} =
      Calls.count({Client, :row_scalar, 1}, fn ->
        IO.iodata_to_binary(run(assigns).())
      end)

    assert calls == 1000, "1,000 rows encoded their identity #{calls} times"

    # Each row's select attributes, as the table drew them, are the bytes event/3's render
    # to for the row's time as its value and its identity.
    drawn =
      for [_, attrs] <-
            Regex.scan(~r/<tr id="[^"]+"><td><button type="button"( [^>]*?) value="/, html),
          do: attrs

    context = assigns.context
    times = Enum.map(sorted_rows(), & &1["seen"])
    assert length(drawn) == 1000

    for {attrs, time} <- Enum.zip(drawn, times) do
      expected =
        Client.event(context, "select", value: time, identity: %{"seen" => time})
        |> Phoenix.HTML.attributes_escape()
        |> Phoenix.HTML.safe_to_string()

      assert attrs == expected
    end

    # Where events are inert, nothing is encoded.
    for mode <- [:neutral, :print] do
      {_html, calls} = Calls.count({Client, :row_scalar, 1}, run(assigns(mode)))
      assert calls == 0, "#{mode} encoded #{calls} identities"
    end
  end

  @tag verifies: "table-identity-once"
  test "1,000 rows named by a time cost bounded reductions, under encoding each identity twice" do
    {reductions, _} = Work.reductions(run(assigns(:live)))

    # Counted 2026-11-18 (#410): 415,683 reductions, where encoding the time as the
    # event's value and again in its identity cost 513,680 (529,680 before macaw_component
    # #92 wrote an identity pair by pair). The bound is about 1.1 times it.
    assert reductions <= 460_000, "1,000 rows named by a time cost #{reductions} reductions"
  end
end
