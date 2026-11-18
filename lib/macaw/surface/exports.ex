defmodule Macaw.Surface.Exports do
  @moduledoc false
  # A placement's exports (spec/03 §5.1): the named state a surface and its cells make
  # public, declared by the placement document and never by a component. Built with the
  # surface and its cells, judged against the surface's state by validation, and resolved
  # by the page against each mirror that reads one (spec/03 §5.2).

  alias Macaw.Layers.{Fault, Names}

  @name ~r/\A[a-z][a-z0-9_]*\z/

  @doc false
  # Exports as given at `at`: `{exports, faults}`, a map of an export's name to a path to
  # state, every name a string. A path is a state's name, a cell's own (`<cell>.<param>`)
  # among them; a cell's `exports` name its own parameters, so `qualified?` is false there.
  @spec new(term(), list(), boolean()) :: {%{String.t() => String.t()}, [Fault.t()]}
  def new(%{} = exports, at, qualified?) when not is_struct(exports) do
    Enum.reduce(exports, {%{}, []}, fn {name, path}, {acc, faults} ->
      {n, p} = {Names.name(name), Names.name(path)}

      if name?(n) and path?(p, qualified?),
        do: {Map.put(acc, n, p), faults},
        else: {acc, faults ++ [{at ++ [if(name?(n), do: n, else: name)], {:type, :name}}]}
    end)
  end

  def new(_other, at, _qualified?), do: {%{}, [{at, {:type, :map}}]}

  defp name?(name), do: is_binary(name) and Regex.match?(@name, name)

  defp path?(path, false), do: name?(path)

  defp path?(path, true) do
    name?(path) or
      (match?([_, _], String.split(path, ".")) and
         Enum.all?(String.split(path, "."), &name?/1))
  end

  @doc false
  # Every export of a surface by name, the surface's own and each cell's as the surface's
  # (`<cell>.<param>`), cells in name order; a name exported twice is `{:duplicate, name}`
  # at the later cell's `[:cells, cell, :exports, name]`.
  @spec all(%{String.t() => String.t()}, %{String.t() => map()}) ::
          {%{String.t() => {String.t(), list()}}, [Fault.t()]}
  def all(own, cells) do
    start = Map.new(own, fn {name, path} -> {name, {path, [:exports, name]}} end)

    Enum.reduce(Enum.sort(cells), {start, []}, fn {cell, %{exports: exports}}, acc ->
      Enum.reduce(Enum.sort(exports), acc, fn {name, param}, {all, faults} ->
        at = [:cells, cell, :exports, name]

        if Map.has_key?(all, name),
          do: {all, faults ++ [{at, {:duplicate, name}}]},
          else: {Map.put(all, name, {cell <> "." <> param, at}), faults}
      end)
    end)
  end

  @doc false
  # The exports judged against the state the surface holds (spec/03 §5.1): `{exports,
  # faults}`, every export by name to its state, a state the surface doesn't hold
  # `{:unknown_state, name}` and a `:local` one `{:local_state, name}`, each at the export.
  @spec validate(%{String.t() => {String.t(), list()}}, %{String.t() => term()}) ::
          {%{String.t() => String.t()}, [Fault.t()]}
  def validate(all, state) do
    faults =
      for {_name, {path, at}} <- Enum.sort(all),
          fault <- judge(Map.fetch(state, path), path, at),
          do: fault

    {Map.new(all, fn {name, {path, _at}} -> {name, path} end), faults}
  end

  defp judge({:ok, %Macaw.State.Source{scope: :local}}, path, at),
    do: [{at, {:local_state, path}}]

  defp judge({:ok, _source}, _path, _at), do: []

  defp judge(:error, path, at) do
    if path in Macaw.State.standard(), do: [], else: [{at, {:unknown_state, path}}]
  end
end
