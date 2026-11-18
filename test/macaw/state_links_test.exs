defmodule Macaw.StateLinksTest do
  # Links with no socket (spec/03 §3.3, #301): given `links:`, a socketless render gives each
  # control the href of the state its event would give, written into the URL.
  use ExUnit.Case, async: true

  alias Macaw.{Registry, Surface}

  @now ~U[2026-11-11 12:00:00Z]
  @rows for {host, v} <- [{"b", 1.0}, {"c", 3.0}, {"a", 2.0}],
            do: %{"t" => @now, "v" => v, "host" => host}

  defp env(extra) do
    [
      sources: %{"services" => {%Macaw.Test.Rows{rows: @rows}, nil}},
      registry: Registry.new!([Macaw.Builtin]),
      now: @now,
      ceiling: 1_000
    ] ++ extra
  end

  defp one_line, do: Surface.build!("status", cells: [{"macaw.table", source: "services"}])
  defp to(params), do: "/s?" <> URI.encode_query(Map.get(params, "status", %{}))
  defp html(safe), do: Phoenix.HTML.safe_to_string(safe)

  @tag verifies: "state-persist-links"
  test "links are socketless only, and a bad links: is every fault by key" do
    links = [to: &to/1]
    {:ok, socketless} = Surface.show(one_line(), env(links: links))
    assert html(socketless) =~ ~s(<a href="/s?table_services.sort=host">host</a>)

    # Once the socket connects, and in a mode with no events, the headers aren't links.
    for mode <- [:live, :neutral, :print] do
      {:ok, safe} = Surface.show(one_line(), env(links: links, mode: mode))
      refute html(safe) =~ "<a href", "links in #{mode}"
    end

    # links: nil is no links.
    {:ok, plain} = Surface.show(one_line(), env(links: nil))
    refute html(plain) =~ "<a href"

    assert Surface.show(one_line(), env(links: "x")) == {:error, [{[:links], {:type, :keyword}}]}

    assert Surface.show(one_line(), env(links: [params: [], to: 1, at: "/"])) ==
             {:error,
              [
                {[:links, :at], :unknown_key},
                {[:links, :params], {:type, :map}},
                {[:links, :to], :not_a_function}
              ]}

    assert Surface.show(one_line(), env(links: [])) == {:error, [{[:links, :to], :required}]}

    # render/2 has no fault to answer: links it can't use are a wrong call, in any mode.
    {:ok, validated} =
      Surface.validate(one_line(), Registry.new!([Macaw.Builtin]), env([])[:sources])

    assert_raise MatchError, fn ->
      Surface.render(validated, env(links: [to: "/"], mode: :live))
    end

    # render/3 of a fetch writes the links show/2 writes.
    fetched = Surface.fetch(validated, env([]))
    assert html(Surface.render(validated, fetched, env(links: links))) == html(socketless)

    assert_raise MatchError, fn ->
      Surface.render(validated, fetched, env(links: [to: "/"], mode: :live))
    end
  end

  @tag verifies: "state-persist-links"
  test "an event the state would refuse has no link, and its control stays the button" do
    # The sort is a state that allows only "v": sorting by any other column is refused, so
    # only v's header is a link.
    surface =
      Surface.build!("status",
        state: %{"sort" => %{type: :text, values: ["v"], initial: "v"}},
        cells: [
          {"macaw.table",
           source: "services",
           settings: %{"sort" => {:state, "sort"}},
           actions: [%{on: "sort", set: "sort", value: {:event, [:value, "sort"]}}]}
        ]
      )

    {:ok, safe} = Surface.show(surface, env(links: [to: &to/1]))
    html = html(safe)

    assert html =~ ~s{<th scope="col" aria-sort="ascending"><a href="/s?">v (ms)</a>}
    assert html =~ ~s(<button type="button" phx-click="mw-event")
    assert html =~ ~s( value="host">host</button>)
  end
end
