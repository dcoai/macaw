defmodule Macaw.Page.Param do
  @moduledoc false
  # A page's params (spec/06 §5, page params): each a parameter (`Macaw.Data.Parameter`)
  # of a data-model type, with `values_from` beside its keys, and how a request's values
  # are read against them. Values from a URL are text, read by state's text forms
  # (`Macaw.State.Text`), so a page param and a persisted state read one URL alike.

  alias Macaw.ColorType
  alias Macaw.Data.Parameter
  alias Macaw.Layers.{Fault, Names}
  alias Macaw.State.Text

  @types [:time, :number, :category, :text, :color, :point]
  @keys [:type, :default, :values, :values_from, :doc]
  @name ~r/\A[a-z][a-z0-9_]*\z/
  @values_from ~r/\A[a-z][a-z0-9_]*\.[a-z][a-z0-9_]*\z/

  @doc false
  # The params by name: `{params, faults}`, each fault at `[:params, name | path]`. A param
  # is held as a parameter's map, its `values_from` among its keys when given.
  @spec build(term(), [String.t()]) :: {%{String.t() => map()}, [Fault.t()]}
  def build(%{} = params, path_params) when not is_struct(params) do
    Enum.reduce(params, {%{}, []}, fn {given, attrs}, {acc, faults} ->
      name = Names.name(given)

      if is_binary(name) and Regex.match?(@name, name) do
        case param(attrs, name in path_params) do
          {:ok, param} -> {Map.put(acc, name, param), faults}
          {:error, more} -> {acc, faults ++ for({p, r} <- more, do: {[:params, name | p], r})}
        end
      else
        {acc, faults ++ [{[:params, given], {:type, :name}}]}
      end
    end)
  end

  def build(_other, _path_params), do: {%{}, [{[:params], {:type, :map}}]}

  defp param(attrs, path?) when is_list(attrs) do
    if Keyword.keyword?(attrs),
      do: param(Map.new(attrs), path?),
      else: {:error, [{[], {:type, :map}}]}
  end

  defp param(%{} = attrs, path?) when not is_struct(attrs) do
    unknown = for key <- Map.keys(attrs), key not in @keys, do: {[key], :unknown_key}
    {values_from, vf} = values_from(attrs)
    parameter = Map.take(attrs, [:type, :default, :values, :doc])

    type =
      case Map.fetch(attrs, :type) do
        {:ok, type} when type in @types -> []
        {:ok, _other} -> [{[:type], {:enum, @types}}]
        :error -> []
      end

    # The parameter's own faults, its type's judged here for the six alone.
    checked =
      case ColorType.check(parameter) do
        :ok -> []
        {:error, faults} -> Enum.reject(faults, &match?({[:type], {:enum, _}}, &1))
      end

    path = if path? and Map.has_key?(attrs, :default), do: [{[:default], :path_param}], else: []

    case Fault.sort(unknown ++ type ++ checked ++ vf ++ path) do
      [] ->
        {:ok, if(values_from, do: Map.put(parameter, :values_from, values_from), else: parameter)}

      faults ->
        {:error, faults}
    end
  end

  defp param(_other, _path?), do: {:error, [{[], {:type, :map}}]}

  defp values_from(%{values_from: given} = attrs) do
    cond do
      not (is_binary(given) and Regex.match?(@values_from, given)) ->
        {nil, [{[:values_from], {:type, :values_from}}]}

      Map.get(attrs, :values) != nil ->
        {nil, [{[:values_from], :values_and_values_from}]}

      true ->
        {given, []}
    end
  end

  defp values_from(_attrs), do: {nil, []}

  @doc false
  # The parameter as `Macaw.Data.Parameter` judges values: `values_from` set aside.
  @spec parameter(map()) :: Parameter.t()
  def parameter(param), do: Map.delete(param, :values_from)

  @doc false
  # The given values read against the params (spec/06 §5): text by type, other terms as
  # they are, the empty string and an undeclared name not given. `parameters` are the
  # params as `Macaw.Data.Parameter` judges values, built once with the page (#417), and
  # the given names are read once: an atom key as its spelling, a string key first.
  @spec read(%{String.t() => map()}, %{String.t() => Parameter.t()}, term()) ::
          {:ok, map()} | {:not_found, [Fault.t(), ...]}
  def read(params, parameters, given) when is_map(given) and not is_struct(given) do
    given = named(given)

    {values, unread} =
      Enum.reduce(params, {%{}, []}, fn {name, param}, {values, unread} ->
        case Map.fetch(given, name) do
          :error -> {values, unread}
          {:ok, ""} -> {values, unread}
          {:ok, text} when is_binary(text) -> text(param, name, text, values, unread)
          {:ok, value} -> {Map.put(values, name, value), unread}
        end
      end)

    case ColorType.validate(parameters, values) do
      {:ok, read} when unread == [] -> {:ok, read}
      {:ok, _read} -> {:not_found, Fault.sort(unread)}
      {:error, faults} -> {:not_found, Fault.sort(unread ++ faults)}
    end
  end

  def read(_params, _parameters, _given), do: {:not_found, [{[], {:type, :map}}]}

  # The given values by name: an atom key as its spelling, a string key over it.
  defp named(given) do
    case for({key, value} <- given, is_atom(key), do: {Atom.to_string(key), value}) do
      [] -> given
      atoms -> Map.merge(Map.new(atoms), given)
    end
  end

  defp text(param, name, text, values, unread) do
    source = %Macaw.State.Source{type: param.type, values: Map.get(param, :values)}

    case Text.read(source, text) do
      {:ok, value} -> {Map.put(values, name, value), unread}
      :error -> {values, unread ++ [{[name], {:type, param.type}}]}
    end
  end
end
