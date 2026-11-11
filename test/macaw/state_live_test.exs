defmodule Macaw.StateLiveTest do
  # A click on a table's sort button, end to end through a LiveView (spec/03 §1.6), driven
  # by Phoenix.LiveViewTest: the first render with no socket, the connected mount, and a
  # click sent as LiveView's client sends it, through the test endpoint (#293).
  use ExUnit.Case, async: true

  import Phoenix.ConnTest, only: [build_conn: 0]
  import Phoenix.LiveViewTest

  alias Macaw.Test.StatusLive

  @endpoint Macaw.Test.Endpoint

  defp hosts(html),
    do: Regex.scan(~r/<td>([abc])<\/td>/, html, capture: :all_but_first) |> List.flatten()

  @tag verifies: "state-live"
  test "a click on a sort button reaches handle_event as mw-event, and the rows re-order" do
    # Socketless, the first render a visit gets: the initial sort, v ascending, the wire
    # already in the markup, doing nothing until the socket connects.
    {:ok, socketless} = StatusLive.mount(%{}, %{}, %Phoenix.LiveView.Socket{})
    first = socketless.assigns |> StatusLive.render() |> rendered_to_string()
    assert hosts(first) == ["b", "a", "c"]
    assert first =~ ~s(phx-click="mw-event")

    # Connected, through the endpoint: the same order.
    {:ok, view, html} = live_isolated(build_conn(), StatusLive)
    assert hosts(html) == ["b", "a", "c"]

    # A click on the host header's sort button: LiveView sends its phx-click with its
    # phx-value-mw, read by event/3 and applied by apply/2.
    clicked = view |> element(~s(th button[value="host"])) |> render_click()
    assert hosts(clicked) == ["a", "b", "c"]

    assert clicked =~
             ~s(<th scope="col" aria-sort="ascending"><button type="button" phx-click="mw-event")

    by_t = view |> element(~s(th button[value="t"])) |> render_click()
    assert hosts(by_t) == ["b", "c", "a"]

    # A payload the surface doesn't know is answered as faults, the rows unchanged.
    refused = render_click(view, "mw-event", %{"mw" => "{}"})
    assert hosts(refused) == ["b", "c", "a"]
    assert refused =~ "<li>[:instance] :required</li>"
  end

  @tag verifies: "state-defaults"
  test "a table written in one line sorts by click, and a second click flips its order" do
    {:ok, view, html} =
      live_isolated(build_conn(), StatusLive, session: %{"surface" => "one_line"})

    # Delivered order: no sort yet.
    assert hosts(html) == ["b", "c", "a"]

    by_host = view |> element(~s(th button[value="host"])) |> render_click()
    assert hosts(by_host) == ["a", "b", "c"]
    assert by_host =~ ~s(<th scope="col" aria-sort="ascending">)

    flipped = view |> element(~s(th button[value="host"])) |> render_click()
    assert hosts(flipped) == ["c", "b", "a"]
    assert flipped =~ ~s(<th scope="col" aria-sort="descending">)

    again = view |> element(~s(th button[value="host"])) |> render_click()
    assert hosts(again) == ["a", "b", "c"]
    refute again =~ "<li>"
  end

  @tag verifies: "state-persist-url"
  test "a sort survives a reload through the URL, and a shared link restores the view" do
    {:ok, view, html} =
      live_isolated(build_conn(), StatusLive, session: %{"surface" => "one_line"})

    # Nothing has changed, so nothing reaches the URL.
    assert html =~ ~s(<p id="query"></p>)

    view |> element(~s(th button[value="host"])) |> render_click()
    sorted = view |> element(~s(th button[value="host"])) |> render_click()
    assert hosts(sorted) == ["c", "b", "a"]

    [_, query] = Regex.run(~r/<p id="query">([^<]*)<\/p>/, sorted)
    query = String.replace(query, "&amp;", "&")
    assert query == "status[table_services.order]=desc&status[table_services.sort]=host"

    # A new visit with that query, as a reload or a shared link brings it: the same view.
    params = Plug.Conn.Query.decode(query)

    {:ok, _view, reloaded} =
      live_isolated(build_conn(), StatusLive,
        session: %{"surface" => "one_line", "params" => params}
      )

    assert hosts(reloaded) == ["c", "b", "a"]
    assert reloaded =~ ~s(<th scope="col" aria-sort="descending">)
    refute reloaded =~ "<li>"

    # A tampered link restores what it can and names the rest.
    tampered = put_in(params, ["status", "table_services.order"], "sideways")

    {:ok, _view, partial} =
      live_isolated(build_conn(), StatusLive,
        session: %{"surface" => "one_line", "params" => tampered}
      )

    assert hosts(partial) == ["a", "b", "c"]

    assert partial =~
             ~s(<li>[:state, &quot;table_services.order&quot;] {:not_allowed, &quot;sideways&quot;}</li>)
  end

  # A visit with no socket, as a bot or a reader without JavaScript makes it: the render
  # mount gives before connecting, from the session's params.
  defp socketless(session) do
    {:ok, socket} = StatusLive.mount(%{}, session, %Phoenix.LiveView.Socket{})
    socket.assigns |> StatusLive.render() |> rendered_to_string()
  end

  defp sort_href(html, column) do
    [_, href] = Regex.run(~r/<a href="([^"]*)">#{column}<\/a>/, html)
    String.replace(href, "&amp;", "&")
  end

  defp follow(href, session) do
    %URI{path: "/status", query: query} = URI.parse(href)
    socketless(Map.put(session, "params", Plug.Conn.Query.decode(query)))
  end

  @tag verifies: "state-persist-links"
  test "with links and no socket, the sort headers are links, and following them sorts" do
    session = %{"surface" => "one_line", "links" => true, "params" => %{"page" => "2"}}
    first = socketless(session)
    assert hosts(first) == ["b", "c", "a"]

    # Every header is a link and nothing carries the event wire, so it works with no socket.
    refute first =~ "phx-click"
    refute first =~ "<button"
    href = sort_href(first, "host")
    # The visit's other params are kept, and the sort a click gives is written, the order
    # left out while it is its initial asc.
    assert href == "/status?page=2&status[table_services.sort]=host"

    by_host = follow(href, session)
    assert hosts(by_host) == ["a", "b", "c"]
    assert by_host =~ ~s(<th scope="col" aria-sort="ascending"><a href=)

    # The sorted column's link flips its order, as a second click would.
    flipped = follow(sort_href(by_host, "host"), session)
    assert hosts(flipped) == ["c", "b", "a"]
    assert flipped =~ ~s(<th scope="col" aria-sort="descending"><a href=)

    # Connected, the page renders :live, where the headers are the buttons again.
    {:ok, view, html} = live_isolated(build_conn(), StatusLive, session: session)
    refute html =~ "<a href"
    clicked = view |> element(~s(th button[value="host"])) |> render_click()
    assert hosts(clicked) == ["a", "b", "c"]

    # With no links given, a socketless render keeps its buttons.
    plain = socketless(%{"surface" => "one_line"})
    refute plain =~ "<a href"
    assert plain =~ ~s(phx-click="mw-event")
  end

  @tag verifies: "state-wire-terms"
  test "a click on a row named by a time selects the row's identity as the DateTime it is" do
    {:ok, view, html} = live_isolated(build_conn(), Macaw.Test.PickLive)
    assert html =~ ~s(<p id="selection">{:ok, nil}</p>)

    # The button's text and value attribute are the identity spelled for a reader (whole
    # seconds without a fraction); the event carries the term, precision and all, written
    # for the wire and read back at the edge, so the selection equals the row's identity.
    picked = view |> element("button", "Select 2026-11-10T10:00:00Z") |> render_click()

    assert picked =~
             ~s(<p id="selection">{:ok, %{&quot;t&quot; =&gt; ~U[2026-11-10 10:00:00.000000Z]}}</p>)

    picked = view |> element("button", "Select 2026-11-10T11:00:00.250Z") |> render_click()

    assert picked =~
             ~s(<p id="selection">{:ok, %{&quot;t&quot; =&gt; ~U[2026-11-10 11:00:00.250Z]}}</p>)

    assert picked =~ ~s(<p id="faults">[]</p>)
  end
end
