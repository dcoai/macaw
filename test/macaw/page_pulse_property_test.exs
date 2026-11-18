defmodule Macaw.PagePulsePropertyTest do
  # A page pulse learns what its derived sources ran and changed from the engine's answer,
  # shows the engine only the deliveries that changed, and serves their answers from a
  # cache (spec/03 §6.3, #415). Over generated pages and changes, every pulse answers what
  # the engine read around it answers: a shadow engine is shown every export's and feed's
  # delivery on every pulse, and what ran, what changed, the runs and the answers are read
  # from its `runs/1` and `outputs/1` before and after.
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Macaw.{Page, Registry, State, Surface}
  alias Macaw.Data.{Delivery, Derived, Schema}
  alias Macaw.Data.Derived.Engine
  alias Macaw.Page.Pulse
  alias Macaw.Test.Rows

  @registry Registry.new!([Macaw.Builtin, Macaw.Test.BoardPackage])
  @number Schema.new!(%{n: %{type: :number}})

  @count "fn inputs -> [%{n: inputs |> Enum.flat_map(fn {_k, rows} -> rows end) |> Enum.count()}] end"
  @sum "fn inputs -> [%{n: inputs |> Enum.flat_map(fn {_k, rows} -> rows end) |> Enum.flat_map(&Map.values/1) |> Enum.sum()}] end"

  # A page: `k` number states on surface "w", each exported as `e<i>`, a mirror of the
  # first on surface "m", and derived sources each reading some of the exports and,
  # perhaps, the feed "ticks", answering a count or a sum of what they read.
  defp page_gen do
    gen all(
          k <- integer(1..5),
          reads <-
            list_of(
              tuple(
                {map(list_of(integer(1..k), min_length: 1, max_length: k), &Enum.uniq/1),
                 boolean(), member_of([@count, @sum])}
              ),
              min_length: 1,
              max_length: 6
            )
        ) do
      {k, reads}
    end
  end

  defp change_gen(k) do
    one_of([
      tuple({constant(:put), integer(1..k), one_of([constant(nil), integer(-3..3)])}),
      tuple({constant(:tick), integer(0..2)}),
      tuple({constant(:run), integer(0..300)})
    ])
  end

  defp build({k, reads}) do
    names = for i <- 1..k, do: "s#{i}"

    w =
      Surface.build!("w",
        state: Map.new(names, &{&1, %{type: :number}}),
        exports: Map.new(names, &{"e" <> &1, &1}),
        cells: [%{name: "t", component: "macaw.table", source: "services"}]
      )

    m =
      Surface.build!("m",
        state: %{"s1" => %{type: :number, from: {:export, "w", "es1"}}},
        cells: [%{name: "t", component: "macaw.table", source: "services"}]
      )

    derived =
      for {{exports, ticks?, fun}, j} <- Enum.with_index(reads), into: %{} do
        from =
          for(i <- exports, do: {{:source, "w.es#{i}"}, nil}) ++
            if ticks?, do: [{{:source, "ticks"}, nil}], else: []

        {"d#{j}",
         Derived.new!(id: String.to_atom("d#{j}"), from: from, schema: @number, elixir: fun)}
      end

    {:ok, page} =
      Page.new(
        name: "p",
        path: "/p",
        title: "P",
        h1: "P",
        template: ["flat"],
        regions: %{"main" => ["w", "m"]}
      )

    {:ok, validated} =
      Page.validate(page, @registry,
        surfaces: %{"w" => w, "m" => m},
        sources: %{"services" => {%Rows{}, nil}, "ticks" => {%Rows{}, nil}},
        derived: derived
      )

    states =
      for {_region, vs} <- validated.regions, v <- vs, into: %{} do
        {:ok, state} = State.new(v)
        {v.surface.name, state}
      end

    {:ok, pulse} = Pulse.new(validated, states, debounce: 50)
    names = Enum.map(Map.keys(derived), &[&1])
    {pulse, validated.graph, k, names}
  end

  # What the engine is shown on a pulse, as a shadow sees it: every export's delivery, of
  # its state's value now, and the feed's last delivery.
  defp shown(pulse, k, ticks) do
    values = State.values(Pulse.states(pulse)["w"])

    exports =
      for i <- 1..k, into: %{} do
        value = Map.get(values, "s#{i}")
        rows = if value == nil, do: [], else: [%{"es#{i}" => value}]
        {"w.es#{i}", Delivery.new!(rows)}
      end

    schemas =
      for i <- 1..k, into: %{}, do: {"w.es#{i}", Schema.new!(%{"es#{i}" => %{type: :number}})}

    case ticks do
      nil -> {exports, schemas}
      delivery -> {Map.put(exports, "ticks", delivery), Map.put(schemas, "ticks", @number)}
    end
  end

  # The shadow's pulse at `now`: what ran and changed, read from its runs and outputs.
  defp shadow(engine, {deliveries, schemas}, now) do
    {runs, outputs} = {Engine.runs(engine), Engine.outputs(engine)}
    engine = engine |> Engine.push(deliveries, schemas, now) |> Engine.run(now)
    ran = for {[name], n} <- Engine.runs(engine), n > Map.fetch!(runs, [name]), do: name

    changed =
      for {[name], out} <- Engine.outputs(engine), Map.get(outputs, [name]) !== out, do: name

    {engine, ran, Enum.sort(changed)}
  end

  defp agree!(pulse, engine, names) do
    for [name] = path <- names do
      {:ok, output} = Engine.source(engine, path)
      assert Pulse.sources(pulse, %{})[name] == {output, nil}
      assert Map.get(Pulse.runs(pulse), {:derived, name}) == nonzero(Engine.runs(engine)[path])
    end
  end

  defp nonzero(0), do: nil
  defp nonzero(n), do: n

  @tag verifies: "dag-pulse-bookkeeping"
  property "every pulse's ran, changed, runs and answers are the engine's, over generated pages" do
    check all(
            page <- page_gen(),
            changes <- list_of(change_gen(elem(page, 0)), max_length: 25),
            max_runs: 60
          ) do
      {pulse, graph, k, names} = build(page)
      {engine, _ran, _changed} = shadow(graph.engine, shown(pulse, k, nil), 0)
      agree!(pulse, engine, names)

      Enum.reduce(changes, {pulse, engine, nil, 0}, fn change, {pulse, engine, ticks, now} ->
        case change do
          {:put, i, value} ->
            {:ok, pulse, _changed, _dropped} = Pulse.put(pulse, "w", %{"s#{i}" => value}, now)
            {pulse, engine, ticks, now}

          {:tick, n} ->
            delivery = Delivery.new!([%{"n" => n}])
            pulse = Pulse.deliver(pulse, %{"ticks" => delivery}, %{"ticks" => @number}, now)
            {pulse, engine, delivery, now}

          {:run, later} ->
            now = now + later
            due = Pulse.due(pulse)
            {pulse, changed} = Pulse.run(pulse, now)

            if is_integer(due) and now >= due do
              {engine, ran, shadow_changed} = shadow(engine, shown(pulse, k, ticks), now)
              assert changed.derived == shadow_changed
              ranked = Enum.sort_by(ran, &{Map.fetch!(graph.ranks, {:derived, &1}), &1})
              assert for({:derived, name} <- Pulse.last(pulse), do: name) == ranked
              assert Pulse.due(pulse) == nil
              agree!(pulse, engine, names)
              {pulse, engine, ticks, now}
            else
              assert changed == %{states: %{}, derived: [], dropped: []}
              {pulse, engine, ticks, now}
            end
        end
      end)
    end
  end
end
