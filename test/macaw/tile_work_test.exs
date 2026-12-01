defmodule Macaw.TileWorkTest do
  # The status grid and the feed do once per render what every tile and item shares
  # (spec/05 §6.2, §6.5, #408): the id prefix, the detail's unit, the states' names and
  # roles, built once; each value's text escaped as iodata; and no sort of a delivery in
  # the tiles' order. Not async: counts of calls and reductions want no other test loading
  # code.
  use ExUnit.Case, async: false

  alias Macaw.Builtin.{Feed, StatusGrid}
  alias Macaw.Data.{Delivery, Schema}
  alias Macaw.Test.{Calls, Renders, Work}

  @now ~U[2026-11-02 00:00:00Z]

  @schema Schema.new!(%{
            "host" => %{type: :category, identity: true, label: "Host"},
            "seen" => %{type: :time},
            "state" => %{
              type: :category,
              values: [%{value: "up", name: "Up"}, %{value: "down", name: "Down"}, "unknown"],
              status: %{"up" => :good, "down" => :bad}
            },
            "ms" => %{type: :number, unit: "ms"}
          })

  # 1,000 rows, in the order of their hosts' names, newest first.
  defp rows do
    for i <- 1..1000 do
      %{
        "host" => "h" <> String.pad_leading(Integer.to_string(i), 4, "0"),
        "seen" => DateTime.add(@now, -i, :second),
        "state" => Enum.at(["up", "down", "unknown", nil], rem(i, 4)),
        "ms" => if(rem(i, 5) == 0, do: nil, else: i * 1.5)
      }
    end
  end

  defp delivery do
    types = %{"host" => :category, "seen" => :time, "state" => :category, "ms" => :number}
    Delivery.new!(Macaw.Data.Table.from!(rows(), types: types))
  end

  defp grid do
    binding = %{"name" => "host", "status" => "state", "detail" => "ms"}
    assigns(StatusGrid, %{}, binding)
  end

  defp feed do
    binding = %{"t" => "seen", "title" => "host", "body" => "ms", "level" => "state"}
    assigns(Feed, %{"limit" => 1000}, binding)
  end

  defp assigns(module, settings, binding) do
    Renders.assigns(module,
      settings: settings,
      bindings: %{"rows" => binding},
      schemas: %{"rows" => @schema},
      deliveries: %{"rows" => delivery()}
    )
  end

  defp render(module, assigns),
    do: fn -> module.render(:content, assigns) |> Phoenix.HTML.Safe.to_iodata() end

  @tag verifies: "builtins-per-render"
  test "a 1,000-tile status grid and a 1,000-item feed do per render what their tiles share" do
    for {module, assigns} <- [{StatusGrid, grid()}, {Feed, feed()}] do
      run = render(module, assigns)
      count = fn mfa -> elem(Calls.count(mfa, run), 1) end

      assert count.({Regex, :match?, 2}) <= 5, "#{inspect(module)} ran a regex per tile"
      assert count.({Macaw.Component.Context, :id, 2}) <= 1, "#{inspect(module)}: an id each"
      assert count.({Macaw.Units.Unit, :symbol, 2}) <= 1, "#{inspect(module)}: a unit each"
      assert count.({Schema, :value_names, 2}) <= 1, "#{inspect(module)}: names each"
      assert count.({Phoenix.HTML, :safe_to_string, 1}) == 0, "#{inspect(module)} flattened"
    end

    {_io, sorts} =
      Calls.count({Macaw.Data.Source.Order, :sort_with, 4}, render(StatusGrid, grid()))

    assert sorts == 0, "a delivery in the tiles' order was sorted again"
  end

  @tag verifies: "builtins-per-render"
  test "a 1,000-tile status grid and a 1,000-item feed cost a bounded number of reductions" do
    {grid_work, _io} = Work.reductions(render(StatusGrid, grid()))
    {feed_work, _io} = Work.reductions(render(Feed, feed()))
    # Measured 2026-11-18: the grid 313,990 reductions doing per tile what its tiles share,
    # 114,749 doing it once; the feed 261,026 and 192,248. The bounds are about twice them.
    assert grid_work <= 230_000, "a 1,000-tile status grid cost #{grid_work} reductions"
    assert feed_work <= 385_000, "a 1,000-item feed cost #{feed_work} reductions"
  end
end
