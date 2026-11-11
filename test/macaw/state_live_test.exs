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
