defmodule Macaw.Test.PickLive do
  @moduledoc false
  # A test LiveView (spec/03 §1.6, #296): a table whose rows are named by a :time field,
  # its select buttons writing `selection`. It renders the selection it holds, so a test
  # sees that a click writes the row's identity as the term it is.
  use Phoenix.LiveView, log: false

  alias Macaw.{Registry, State, Surface}
  alias Macaw.Data.Schema

  @now ~U[2026-11-10 12:00:00Z]
  @rows for {host, t} <- [
              {"a", ~U[2026-11-10 10:00:00.000000Z]},
              {"b", ~U[2026-11-10 11:00:00.250Z]}
            ],
            do: %{"t" => t, "v" => 1.0, "host" => host}

  @schema Schema.new!(%{
            "t" => %{type: :time},
            "v" => %{type: :number},
            "host" => %{type: :category}
          })

  defp sources, do: %{"runs" => {%Macaw.Test.Rows{rows: @rows, schema: @schema}, nil}}

  @impl true
  def mount(_params, _session, socket) do
    surface =
      Surface.build!("picks",
        cells: [{"macaw.table", source: "runs", settings: %{"identity" => "t"}}]
      )

    {:ok, validated} = Surface.validate(surface, Registry.new!([Macaw.Builtin]), sources())
    {:ok, state} = State.new(validated)
    {:ok, assign(socket, validated: validated, state: state, faults: [])}
  end

  @impl true
  def handle_event("mw-event", params, socket) do
    with {:ok, event} <- State.event(socket.assigns.validated, params, @now),
         {:ok, state, _changed} <- State.apply(socket.assigns.state, event) do
      {:noreply, assign(socket, state: state, faults: [])}
    else
      {:error, faults} -> {:noreply, assign(socket, faults: faults)}
    end
  end

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns,
        html:
          Surface.render(assigns.validated,
            sources: sources(),
            now: @now,
            ceiling: 1_000,
            state: assigns.state,
            mode: :live
          ),
        selection: State.get(assigns.state, "selection")
      )

    ~H"""
    <main>{@html}</main>
    <p id="selection">{inspect(@selection)}</p>
    <p id="faults">{inspect(@faults)}</p>
    """
  end
end
