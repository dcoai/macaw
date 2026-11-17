defmodule Macaw.BudgetContextTest do
  # Each slot's budget is asked in the context its cell renders in (spec/06 §3.5, §3.6;
  # macaw_component 01 §1.4), so a component reading more of its context than the size,
  # its ratio among it, is asked by fetching as rendering would ask it.
  use ExUnit.Case, async: true

  alias Macaw.{Registry, Surface}
  alias Macaw.Component.Drawn
  alias Macaw.Test.Rows

  @now ~U[2026-11-17 12:00:00Z]

  defmodule Asked do
    @moduledoc false
    # A component whose budget reads its context: it tells the test process the context
    # it was asked in, and asks a row per CSS pixel of width at the context's ratio.
    use Macaw.Component, name: "test.asked", kinds: [:content]

    @impl true
    def declarations(_settings), do: {:ok, slots: %{"rows" => %{}}}

    @impl true
    def budget(slot, _settings, {w, _h}, context) do
      send(self(), {:asked, slot, context})
      trunc(w * context.ratio)
    end

    @impl true
    def render(:content, assigns), do: Drawn.render(assigns.drawn, assigns.context)
  end

  defmodule AskedPackage do
    @moduledoc false
    def __members__, do: [Macaw.BudgetContextTest.Asked]
  end

  @registry Registry.new!([AskedPackage])

  defp rows, do: for(s <- 1..50, do: %{"t" => DateTime.add(@now, -s), "v" => s * 1.0})

  defp validated(title) do
    sources = %{"lat" => {%Rows{rows: rows(), name: "lat"}, nil}}

    {:ok, surface} =
      Surface.new(
        name: "s",
        title: title,
        cells: %{
          "a" => %{component: "test.asked", place: %{x: 0, y: 0, w: 6, h: 2}, source: "lat"},
          "b" => %{component: "test.asked", place: %{x: 6, y: 0, w: 3, h: 1}, source: "lat"}
        }
      )

    {:ok, validated} = Surface.validate(surface, @registry, sources)
    {validated, sources}
  end

  defp asked(acc \\ %{}) do
    receive do
      {:asked, "rows", context} -> asked(Map.put(acc, context.instance, context))
    after
      0 -> acc
    end
  end

  @tag verifies: "fetch-budgets"
  test "each slot's budget is asked in the context its cell renders in, at its declared size" do
    links = [params: %{"q" => "1"}, to: &"/page?#{URI.encode_query(&1)}"]

    for title <- [nil, "Ops"],
        extra <- [[], [mode: :live, heading_level: 3, width: 900], [links: links]] do
      {v, sources} = validated(title)
      env = [sources: sources, now: @now, ceiling: 10_000] ++ extra
      {:ok, readers} = Surface.readers(v, env)
      contexts = asked()
      fetched = Surface.fetch(v, env)

      for name <- ["a", "b"] do
        {:ok, cell} = Surface.cell(v, name, fetched, env)
        context = Map.fetch!(contexts, cell.instance)
        assert context == cell.assigns.context, inspect({title, extra, name})
        {w, _h} = context.size
        budget = trunc(w * context.ratio)
        reader = Enum.find(readers, &(&1.cell == name))
        assert {:source, "lat", %{budget: ^budget}} = reader.reader
      end
    end
  end

  @tag verifies: "fetch-bad-env"
  test "a mode, theme, heading level or links a cell's context refuses is a fault of the env" do
    {v, sources} = validated(nil)
    env = [sources: sources, now: @now, ceiling: 100]

    for {key, value} <- [
          mode: :nope,
          theme: :nope,
          heading_level: 0,
          links: :nope,
          links: [to: :nope]
        ] do
      assert {:error, [{[^key | _], _reason} | _]} =
               Surface.readers(v, [{key, value} | env]),
             inspect({key, value})

      fetched = Surface.fetch(v, [{key, value} | env])
      assert fetched["a"] == %{deliveries: %{}, drawn: :invalid}, inspect({key, value})
      assert fetched["b"].drawn == :invalid
    end
  end
end
