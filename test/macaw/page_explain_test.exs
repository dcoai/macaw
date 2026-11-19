defmodule Macaw.PageExplainTest do
  # The page document shown whole, the host's parts marked (spec/06 §1.3, #449).
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Macaw.{Page, Registry, Surface}
  alias Macaw.Test.Rows

  # -- generators --------------------------------------------------------------------------

  @names ~w(alpha beta gamma delta omega)
  @sources ~w(orders services logs metrics)

  defp name, do: StreamData.member_of(@names)
  defp source_name, do: StreamData.member_of(@sources)

  # A map over a few keys, each present or not: `map_of/3` over so few keys runs out of
  # distinct ones (#377). `required` keys are always present.
  defp some(keys, value, required \\ []) do
    keys
    |> Enum.map(fn key ->
      if key in required,
        do: StreamData.map(value, &{key, &1}),
        else: StreamData.one_of([StreamData.constant(nil), StreamData.map(value, &{key, &1})])
    end)
    |> StreamData.fixed_list()
    |> StreamData.map(&Map.new(Enum.reject(&1, fn entry -> entry == nil end)))
  end

  # A secret no name or document word can spell, so finding it anywhere is a leak.
  defp secret do
    gen all(tail <- StreamData.string(:alphanumeric, length: 16)) do
      "sk_" <> tail
    end
  end

  # A cell bound to a host source by its shorthand, by a named slot or to state.
  defp cell do
    StreamData.one_of([
      StreamData.map(source_name(), &%{component: "macaw.table", source: &1}),
      StreamData.map(
        source_name(),
        &%{component: "macaw.table", slots: %{"rows" => %{source: &1}}}
      ),
      StreamData.constant(%{component: "test.note"})
    ])
  end

  # A surface's state: legal values from a host source, or an initial the host gives.
  defp state do
    StreamData.one_of([
      StreamData.map(source_name(), &%{type: :category, values_from: &1 <> ".name"}),
      StreamData.map(name(), &%{type: :category, initial: {:host, &1}}),
      StreamData.constant(%{type: :number, initial: 3})
    ])
  end

  defp surface(name) do
    gen all(
          cells <- some(Enum.take(@names, 3), cell(), ["alpha"]),
          state <- some(Enum.take(@names, 2), state())
        ) do
      surface!(name: name, cells: cells, state: state)
    end
  end

  # A page of one to three surfaces in its main, the last a container of a pane surface
  # when asked, and params whose legal values come from host sources.
  defp page do
    gen all(
          count <- StreamData.integer(1..3),
          surfaces <- StreamData.fixed_list(for(i <- 1..count, do: surface("s#{i}"))),
          pane <- StreamData.one_of([StreamData.constant(nil), surface("pane")]),
          params <-
            some(
              Enum.take(@names, 2),
              StreamData.map(source_name(), &%{type: :category, values_from: &1 <> ".name"})
            )
        ) do
      held = Map.new(surfaces, &{&1.name, &1})

      {fill, held} =
        case pane do
          nil ->
            {Map.keys(held), held}

          pane ->
            box =
              surface!(
                name: "box",
                cells: %{
                  "views" => %{
                    component: "macaw.tabs",
                    settings: %{"label" => "Views"},
                    panes: [%{name: "one", label: "One", surface: "pane"}]
                  }
                }
              )

            {Map.keys(held) ++ ["box"], held |> Map.put("box", box) |> Map.put("pane", pane)}
        end

      page =
        page!(
          name: "home",
          path: "/",
          title: "Home",
          h1: "Home",
          template: ["site"],
          regions: %{"main" => Enum.sort(fill)},
          params: params
        )

      {page, held}
    end
  end

  # The host's configured sources, viewer, values, manager and links, every value a secret.
  defp config do
    gen all(
          sources <- some(@sources, secret()),
          values <- some(@names, secret()),
          viewer <- secret(),
          arg <- secret(),
          token <- secret()
        ) do
      %{
        sources:
          Map.new(sources, fn {name, secret} ->
            {name, {%Rows{name: secret, params: %{"token" => secret}}, %{"key" => secret}}}
          end),
        host: values,
        viewer: %{id: viewer},
        manager: {Macaw.Test.Reader, %{arg: arg}},
        links: [params: %{"token" => token}, to: fn _params -> "/" <> token end],
        secrets: Map.values(sources) ++ Map.values(values) ++ [viewer, arg, token]
      }
    end
  end

  # On the stack layout, so a cell needs no place.
  defp surface!(attrs) do
    order = attrs |> Keyword.fetch!(:cells) |> Map.keys() |> Enum.sort()
    {:ok, surface} = Surface.new([layout: {:stack, order: order}] ++ attrs)
    surface
  end

  defp page!(attrs) do
    {:ok, page} = Page.new(attrs)
    page
  end

  # `Macaw.Page.explain/2`, probed first, so a run without it fails on this assertion.
  defp explain(page, env) do
    assert Code.ensure_loaded?(Page) and function_exported?(Page, :explain, 2),
           "Macaw.Page.explain/2 is not defined"

    Page.explain(page, env)
  end

  # What `explained` holds, as text: a secret anywhere in it is in this.
  defp text(term), do: inspect(term, limit: :infinity, printable_limit: :infinity)

  # -- the round trip ----------------------------------------------------------------------

  describe "the round trip" do
    @tag verifies: "page-explain"
    property "a page and its surfaces, explained and stripped of the host key, rebuild equal" do
      check all({page, held} <- page(), max_runs: 50) do
        assert {:ok, explained} = explain(page, surfaces: held)
        document = Map.delete(explained, :host)

        assert {:ok, ^page} = Page.from_map(Map.take(document, [:version, :page]))
        assert Map.keys(document.surfaces) |> Enum.sort() == Map.keys(held) |> Enum.sort()

        for {name, surface} <- held do
          assert Surface.from_map(Map.fetch!(document.surfaces, name)) == {:ok, surface}
        end
      end
    end

    @tag verifies: "page-explain"
    test "a bad env is a fault by key with nothing read, and an unknown surface at its path" do
      page = page!(name: "home", path: "/", title: "H", h1: "H", template: ["site"])

      assert explain(page, :nope) == {:error, [{[], {:type, :keyword}}]}
      assert explain(page, [1]) == {:error, [{[], {:type, :keyword}}]}

      assert {:error, faults} =
               explain(page,
                 surfaces: [],
                 sources: %{{:not, "a name"} => 1},
                 host: :none,
                 registry: :none,
                 manager: :none,
                 links: [to: :none],
                 extra: 1,
                 viewer: 1,
                 viewer: 2
               )

      assert faults == [
               {[:extra], :unknown_key},
               {[:host], {:type, :map}},
               {[:links, :to], :not_a_function},
               {[:manager], {:type, :reader}},
               {[:registry], {:type, :registry}},
               {[:sources], {:type, :names}},
               {[:surfaces], {:type, :map}},
               {[:viewer], :duplicate}
             ]

      refute text(faults) =~ "a name"
      assert explain(page, []) == {:error, [{[:surfaces], :required}]}

      tabs = %{
        component: "macaw.tabs",
        settings: %{"label" => "V"},
        panes: [%{name: "one", label: "One", surface: "missing"}]
      }

      box = surface!(name: "box", cells: %{"views" => tabs})

      page =
        page!(
          name: "home",
          path: "/",
          title: "H",
          h1: "H",
          template: ["site"],
          regions: %{"main" => ["box", "gone", "bad"]}
        )

      assert explain(page, surfaces: %{"box" => box, "bad" => %{}}) ==
               {:error,
                [
                  {[:regions, "main", 0, :cells, "views", :panes, 0, :surface],
                   {:unknown_surface, "missing"}},
                  {[:regions, "main", 1, :surface], {:unknown_surface, "gone"}},
                  {[:regions, "main", 2, :surface], {:bad_surface, "bad"}}
                ]}
    end
  end

  # -- the host's parts --------------------------------------------------------------------

  describe "the host's parts" do
    @tag verifies: "page-explain-host"
    test "each host part is named, marked, given or not, and bound where the documents bind it" do
      surface =
        surface!(
          name: "overview",
          cells: %{
            "list" => %{component: "macaw.table", source: "orders"},
            "logs" => %{component: "macaw.table", slots: %{"rows" => %{source: "logs"}}}
          },
          state: %{
            "region" => %{type: :category, initial: {:host, "region"}},
            "service" => %{type: :category, values_from: "services.name"}
          }
        )

      page =
        page!(
          name: "home",
          path: "/",
          title: "H",
          h1: "H",
          template: ["site"],
          regions: %{"main" => ["overview"]},
          params: %{"pick" => %{type: :category, values_from: "orders.name"}}
        )

      at = [:surfaces, "overview", :surface]

      assert {:ok, explained} =
               explain(page,
                 surfaces: %{"overview" => surface},
                 sources: %{"orders" => {%Rows{}, nil}, "unused" => {%Rows{}, nil}},
                 registry: Registry.new!([Macaw.Builtin]),
                 viewer: %{id: 7},
                 links: [to: fn _ -> "/" end]
               )

      assert explained.host == %{
               sources: %{
                 "orders" => %{
                   host: true,
                   given: true,
                   bound: [
                     [:page, :params, "pick", :values_from],
                     at ++ [:cells, "list", :source]
                   ]
                 },
                 "logs" => %{
                   host: true,
                   given: false,
                   bound: [at ++ [:cells, "logs", :slots, "rows", :source]]
                 },
                 "services" => %{
                   host: true,
                   given: false,
                   bound: [at ++ [:state, "service", :values_from]]
                 },
                 "unused" => %{host: true, given: true, bound: []}
               },
               values: %{
                 "region" => %{
                   host: true,
                   given: false,
                   bound: [at ++ [:state, "region", :initial]]
                 }
               },
               registry: %{host: true, given: true},
               auth: %{host: true, given: true},
               callbacks: %{
                 "links.to" => %{host: true, given: true},
                 "manager" => %{host: true, given: false}
               }
             }

      assert {:ok, bare} = explain(page, surfaces: %{"overview" => surface}, viewer: nil)
      assert bare.host.registry == %{host: true, given: false}
      assert bare.host.auth == %{host: true, given: false}
      assert bare.host.callbacks["links.to"] == %{host: true, given: false}
    end

    @tag verifies: "page-explain-host"
    property "no configuration value, credential or secret appears, over generated configs" do
      check all({page, held} <- page(), config <- config(), max_runs: 50) do
        assert {:ok, explained} =
                 explain(page,
                   surfaces: held,
                   sources: config.sources,
                   host: config.host,
                   registry: Registry.new!([Macaw.Builtin]),
                   viewer: config.viewer,
                   manager: config.manager,
                   links: config.links
                 )

        shown = text(explained)
        for secret <- config.secrets, do: refute(shown =~ secret)
        refute shown =~ "Macaw.Test.Reader"
        refute shown =~ "Macaw.Builtin"

        # Every host part is marked, and each given source and value is named as given.
        for {_kind, parts} <- Map.take(explained.host, [:sources, :values, :callbacks]),
            {_name, part} <- parts,
            do: assert(part.host == true)

        for key <- [:registry, :auth], do: assert(explained.host[key].host == true)

        for name <- Map.keys(config.sources),
            do: assert(explained.host.sources[name].given)

        for key <- Map.keys(config.host), do: assert(explained.host.values[key].given)

        assert explained.host.auth.given and explained.host.registry.given
        assert explained.host.callbacks["manager"].given

        # A source bound in the documents is named wherever it is given or not, and every
        # path it is bound at reads back its name.
        for {name, %{bound: bound}} <- explained.host.sources, path <- bound do
          assert bound_name(explained, path) == name
        end
      end
    end
  end

  # The source a bound path names in the explained document: its value, or the source part
  # of a `values_from`.
  defp bound_name(explained, path) do
    value = get_in(explained, Enum.map(path, &Access.key!/1))
    value |> String.split(".", parts: 2) |> List.first()
  end
end
