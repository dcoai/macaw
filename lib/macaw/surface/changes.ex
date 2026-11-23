defmodule Macaw.Surface.Changes do
  @moduledoc false
  # What a cell whose actions change a source's rows is handed (spec/13 §3, spec/05 §6.8):
  # whether this viewer may change them, and, rendering `:socketless` with the host's
  # links, the POST form that sends a change with no socket; an add form also gets the
  # source's fields, each with the text the visitor entered and the refusals at it.
  #
  # `"changes"` is `%{"writable", "form"}`: the policy's `write:`, and `nil` or
  # `%{"action", "hidden"}`, the page's address with the view written into its query, as
  # a link to it is (spec/03 §3.3), and the fields every POST carries: the host's
  # `hidden` (a CSRF token) and `"mw-changes"`, the visitor's changes held `:visit`, as
  # text, so a page with no socket keeps them from one POST to the next.

  alias Macaw.Data.Schema
  alias Macaw.State
  alias Macaw.State.Persistence.Url
  alias Macaw.Surface.Validated

  @doc false
  # The cell's settings with its changes' facts put in, for a cell whose actions add or
  # remove rows; any other cell's as they are.
  @spec settings(Validated.t(), String.t(), map(), keyword(), State.t()) :: map()
  def settings(%Validated{changes: changes} = validated, name, settings, env, state)
      when map_size(changes) > 0 do
    cell = Map.fetch!(validated.cells, name)

    case changed(cell.actions) do
      [] ->
        if Enum.any?(cell.actions, &match?(%{reset: :all}, &1)),
          do: Map.put(settings, "changes", %{"writable" => true, "form" => form(state, env)}),
          else: settings

      sources ->
        writable = Enum.all?(sources, &Map.fetch!(state.policies, &1).write)

        settings =
          Map.put(settings, "changes", %{"writable" => writable, "form" => form(state, env)})

        case Enum.find_value(cell.actions, &Map.get(&1, :add)) do
          nil -> settings
          source -> fields(settings, Map.fetch!(changes, source), Map.get(state.feedback, name))
        end
    end
  end

  def settings(_validated, _name, settings, _env, _state), do: settings

  defp changed(actions) do
    for action <- actions,
        effect <- [:add, :remove],
        source = Map.get(action, effect),
        source != nil,
        uniq: true,
        do: source
  end

  # The POST form's facts, socketless with the host's links.
  defp form(state, env) do
    with :socketless <- env[:mode],
         [_ | _] = links <- env[:links] do
      to = Keyword.fetch!(links, :to)
      params = State.persist(state, Url, Keyword.get(links, :params, %{}))
      carried = State.Changes.dump(state, [:visit])

      hidden =
        Enum.sort(Keyword.get(links, :hidden, %{})) ++
          if(carried, do: [{"mw-changes", carried}], else: [])

      %{"action" => to.(params), "hidden" => hidden}
    else
      _no_form -> nil
    end
  end

  # An add form's fields from the source's schema: its identity fields first, then the
  # rest in name order, each with its label, its type, its options for a category with
  # declared values, whether it is required, the text the visitor entered and the
  # refusals at it; the row's own refusals in `"errors"`.
  defp fields(settings, %{description: %{schema: schema}}, feedback) do
    identity = Enum.map(Schema.identity(schema), &to_string/1)
    entered = (feedback && feedback.entered) || %{}
    faults = (feedback && feedback.faults) || []

    names =
      identity ++
        ((schema.fields |> Map.keys() |> Enum.map(&to_string/1) |> Enum.sort()) -- identity)

    fields =
      for field <- names do
        description = Map.fetch!(schema.fields, field)
        label = Map.get(description, :label) || field

        %{
          "name" => field,
          "label" => label,
          "type" => description.type,
          "options" => options(schema, field),
          "required" => field in identity,
          "value" => entered |> Map.get(field, "") |> text(),
          "errors" => for({[:row, ^field | _], reason} <- faults, do: words(label, reason))
        }
      end

    errors =
      for {path, reason} <- faults,
          not match?([:row, field | _] when is_binary(field), path),
          do: words(nil, reason)

    Map.merge(settings, %{"fields" => fields, "errors" => errors})
  end

  defp options(schema, field) do
    case Schema.values(schema, field) do
      nil -> nil
      values -> Enum.map(values, &to_string/1)
    end
  end

  defp text(value) when is_binary(value), do: value
  defp text(_other), do: ""

  @doc false
  # A refusal in words, at its field's label: the host's rule's text as it is, else
  # macaw's own words for its faults.
  @spec words(String.t() | nil, term()) :: String.t()
  def words(_label, reason) when is_binary(reason), do: reason
  def words(label, reason), do: Enum.join(Enum.reject([label, phrase(reason)], &is_nil/1), " ")

  defp phrase(:required), do: "is required"
  defp phrase({:type, :number}), do: "must be a number"
  defp phrase({:type, :time}), do: "must be a date and time"
  defp phrase({:type, :point}), do: "must be a longitude and latitude"
  defp phrase({:type, :color}), do: "must be a color"
  defp phrase({:type, _type}), do: "is not of its type"
  defp phrase({:not_allowed, _value}), do: "is not one of its values"
  defp phrase({:duplicate, _identity}), do: "is already added"
  defp phrase(:unknown_key), do: "is not a field of these rows"
  defp phrase({:limit, :changes, max}), do: "At most #{max} changes can be made."
  defp phrase(:forbidden), do: "These rows can't be changed."
  defp phrase({:rules, :answer}), do: "The row couldn't be checked."
  defp phrase(_other), do: "was refused"
end
