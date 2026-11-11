defmodule Macaw.Test.StatusLive do
  @moduledoc false
  # A test LiveView (spec/03 §1.6): a table whose sort is bound to a state, its sort
  # buttons setting it; or, with the session's "surface" "one_line", a table written in
  # one line, sorting by its default actions (§1.3). One handle_event/3 serves the whole
  # surface, as a host writes it. Its state is in the URL (§3): the session's "params"
  # are the params a visit arrives with, restored at mount, and every change is written
  # back as the query a host would push_patch to. With the session's "links", a render
  # with no socket gives links (§3.3): each sort header a link to /status with its query.
  use Phoenix.LiveView, log: false

  alias Macaw.{Registry, State, Surface}
  alias Macaw.State.Persistence.Url

  @now ~U[2026-11-10 12:00:00Z]
  @rows for {host, v} <- [{"b", 1.0}, {"c", 3.0}, {"a", 2.0}],
            do: %{"t" => @now, "v" => v, "host" => host}

  defp surface(%{"surface" => "one_line"}),
    do: Surface.build!("status", cells: [{"macaw.table", source: "services"}])

  defp surface(_session) do
    Surface.build!("status",
      state: %{"sort" => %{type: :text, initial: "v"}},
      cells: [
        {"macaw.table",
         source: "services",
         settings: %{"sort" => {:state, "sort"}},
         actions: [%{on: "sort", set: "sort", value: {:event, [:value, "sort"]}}]}
      ]
    )
  end

  defp sources, do: %{"services" => {%Macaw.Test.Rows{rows: @rows}, nil}}

  @impl true
  def mount(_params, session, socket) do
    registry = Registry.new!([Macaw.Builtin])
    {:ok, validated} = Surface.validate(surface(session), registry, sources())
    {:ok, state} = State.new(validated)
    {:ok, state, dropped} = State.restore(state, Url, Map.get(session, "params", %{}))
    params = Map.get(session, "params", %{})
    links = if session["links"], do: [params: params, to: &href/1]

    {:ok,
     socket
     |> assign(validated: validated, state: state, faults: dropped, links: links)
     |> shown()}
  end

  @impl true
  def handle_event("mw-event", params, socket) do
    with {:ok, event} <- State.event(socket.assigns.validated, params, @now),
         {:ok, state, _changed} <- State.apply(socket.assigns.state, event) do
      {:noreply, socket |> assign(state: state, faults: []) |> shown()}
    else
      {:error, faults} -> {:noreply, assign(socket, faults: faults)}
    end
  end

  defp shown(socket) do
    mode = if connected?(socket), do: :live, else: :socketless

    html =
      Surface.render(socket.assigns.validated,
        sources: sources(),
        now: @now,
        ceiling: 1_000,
        state: socket.assigns.state,
        mode: mode,
        links: socket.assigns.links
      )

    query = socket.assigns.state |> State.persist(Url, %{}) |> Plug.Conn.Query.encode()
    assign(socket, html: html, query: query)
  end

  defp href(params), do: "/status?" <> Plug.Conn.Query.encode(params)

  @impl true
  def render(assigns) do
    ~H"""
    <main>{@html}</main>
    <p id="query">{@query}</p>
    <ul id="faults">
      <li :for={{path, reason} <- @faults}>{inspect(path)} {inspect(reason)}</li>
    </ul>
    """
  end
end
