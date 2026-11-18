defmodule Macaw.State.Text do
  @moduledoc false
  # A state's values as text and back (spec/03 §3.2): the edge where state meets a URL or
  # a session, as the wire is where it meets the browser's events (#292). Everything a
  # persistence stores is text, or a map of names to text; everything it loads is
  # untrusted, read value by value, and a value that can't be read is a fault, never a
  # raise.

  alias Macaw.Layers.Color
  alias Macaw.State.Source

  @window %{"last" => :last, "from" => :from, "to" => :to, "as_of" => :as_of, "box" => :box}
  @box [:west, :south, :east, :north]

  @doc false
  # A value written as text by its shape: a declared source's type, `:identity` for
  # `selection`, `:window` for `window`: `{:ok, text}`, `nil` the empty string, or `:error`
  # for a value with no text form, a theme color (which the wire refuses too, #292).
  @spec write(Source.t() | :identity | :window, term()) :: {:ok, String.t() | map()} | :error
  def write(_shape, nil), do: {:ok, ""}
  def write({:preference, name}, value), do: Macaw.State.Preferences.write(name, value)

  # A `multi` source's values (spec/03 §1.7): a map of each value's position to its text,
  # `"0"` first, so a list is held in persistence's one shape, text or names to text.
  def write(%Source{multi: true} = source, values) when is_list(values) do
    one = %{source | multi: false}
    texts = Enum.map(values, &write(one, &1))

    if Enum.all?(texts, &match?({:ok, _text}, &1)),
      do:
        {:ok,
         texts |> Enum.with_index() |> Map.new(fn {{:ok, t}, i} -> {Integer.to_string(i), t} end)},
      else: :error
  end

  def write(%Source{type: :color}, %Color{} = color), do: {:ok, Color.to_css(color)}
  def write(%Source{type: :color}, _theme_color), do: :error
  def write(%Source{type: type}, value), do: {:ok, scalar(type, value)}

  def write(:window, %{} = window) do
    {:ok,
     Map.new(window, fn
       {:last, seconds} -> {"last", number(seconds)}
       {:box, box} -> {"box", Enum.map_join(@box, ",", &number(Map.fetch!(box, &1)))}
       {key, n} when is_number(n) -> {Atom.to_string(key), number(n)}
       {key, time} -> {Atom.to_string(key), time(time)}
     end)}
  end

  def write(:identity, %{} = identity),
    do: {:ok, Map.new(identity, fn {f, v} -> {to_string(f), scalar(nil, v)} end)}

  def write(:identity, value), do: {:ok, scalar(nil, value)}

  defp scalar(:time, %DateTime{} = time), do: time(time)
  defp scalar(:point, {lon, lat}), do: number(lon) <> "," <> number(lat)
  defp scalar(_type, %DateTime{} = time), do: time(time)
  defp scalar(_type, value) when is_number(value), do: number(value)
  defp scalar(_type, value) when is_binary(value), do: value
  defp scalar(_type, value) when is_atom(value), do: Atom.to_string(value)

  defp number(n) when is_integer(n), do: Integer.to_string(n)
  defp number(n) when is_float(n), do: Float.to_string(n)

  defp time(time), do: time |> DateTime.shift_zone!("Etc/UTC") |> DateTime.to_iso8601()

  @doc false
  # Text read back into a value of the shape: `{:ok, value}` or `:error`. The empty string
  # is `nil`. `fields` types an identity's fields, as the wire types them (spec/03 §1.6); a
  # field it doesn't type, and a scalar identity, are read as text.
  @spec read(Source.t() | :identity | :window, term(), map()) :: {:ok, term()} | :error
  def read(shape, text, fields \\ %{})
  def read(_shape, "", _fields), do: {:ok, nil}
  def read({:preference, name}, text, _fields), do: Macaw.State.Preferences.read(name, text)

  def read(%Source{multi: true}, text, _fields) when is_binary(text), do: :error

  # A `multi` source's text, its values by position from `"0"`, every position once.
  def read(%Source{multi: true} = source, %{} = map, _fields) do
    one = %{source | multi: false}
    positions = for i <- 0..(map_size(map) - 1)//1, do: Integer.to_string(i)

    if Enum.sort(Map.keys(map)) == Enum.sort(positions) do
      Enum.reduce_while(positions, {:ok, []}, fn i, {:ok, acc} ->
        case Map.fetch!(map, i) do
          text when is_binary(text) and text != "" ->
            case read(one, text) do
              {:ok, value} -> {:cont, {:ok, acc ++ [value]}}
              :error -> {:halt, :error}
            end

          _other ->
            {:halt, :error}
        end
      end)
    else
      :error
    end
  end

  def read(%Source{type: type, values: values}, text, _fields) when is_binary(text),
    do: scalar(type, values, text)

  def read(:identity, %{} = map, fields) when map_size(map) > 0 do
    Enum.reduce_while(map, {:ok, %{}}, fn
      {field, text}, {:ok, acc}
      when is_binary(field) and field != "" and is_binary(text) and text != "" ->
        case scalar(Map.get(fields, field, :text), nil, text) do
          {:ok, value} -> {:cont, {:ok, Map.put(acc, field, value)}}
          :error -> {:halt, :error}
        end

      _other, _acc ->
        {:halt, :error}
    end)
  end

  def read(:identity, text, _fields) when is_binary(text), do: {:ok, text}

  def read(:window, %{} = map, _fields) do
    Enum.reduce_while(map, {:ok, %{}}, fn {key, text}, {:ok, acc} ->
      with {:ok, atom} <- Map.fetch(@window, key),
           true <- is_binary(text),
           {:ok, value} <- window_entry(atom, text) do
        {:cont, {:ok, Map.put(acc, atom, value)}}
      else
        _bad -> {:halt, :error}
      end
    end)
  end

  def read(_shape, _other, _fields), do: :error

  # A window's entry by its key: `last` a number, `as_of` a time, `from` and `to` a time
  # or else a number (a numeric range), `box` its four bounds, `west,south,east,north`.
  defp window_entry(:last, text), do: scalar(:number, nil, text)
  defp window_entry(:as_of, text), do: scalar(:time, nil, text)

  defp window_entry(:box, text) do
    with [_w, _s, _e, _n] = bounds <- String.split(text, ","),
         numbers = Enum.map(bounds, &scalar(:number, nil, &1)),
         true <- Enum.all?(numbers, &match?({:ok, _n}, &1)) do
      {:ok, Map.new(Enum.zip(@box, Enum.map(numbers, &elem(&1, 1))))}
    else
      _bad -> :error
    end
  end

  defp window_entry(_from_or_to, text) do
    case scalar(:time, nil, text) do
      {:ok, time} -> {:ok, time}
      :error -> scalar(:number, nil, text)
    end
  end

  defp scalar(:text, _values, text), do: {:ok, text}

  # A category's text is one of its values by spelling, when it has values.
  defp scalar(:category, nil, text), do: {:ok, text}

  defp scalar(:category, values, text) do
    case Enum.find(values, &(to_string(&1) == text)) do
      nil -> {:ok, text}
      value -> {:ok, value}
    end
  end

  defp scalar(:number, _values, text) do
    case Integer.parse(text) do
      {n, ""} ->
        {:ok, n}

      _not_integer ->
        case Float.parse(text) do
          {n, ""} -> {:ok, n}
          _other -> :error
        end
    end
  end

  defp scalar(:time, _values, text) do
    case DateTime.from_iso8601(text) do
      {:ok, time, _offset} -> {:ok, DateTime.shift_zone!(time, "Etc/UTC")}
      {:error, _reason} -> :error
    end
  end

  defp scalar(:point, _values, text) do
    with [lon, lat] <- String.split(text, ","),
         {:ok, lon} <- scalar(:number, nil, lon),
         {:ok, lat} <- scalar(:number, nil, lat) do
      {:ok, {lon, lat}}
    else
      _bad -> :error
    end
  end

  defp scalar(:color, _values, text) do
    case Color.parse(text) do
      nil -> :error
      color -> {:ok, color}
    end
  end

  defp scalar(_other, _values, _text), do: :error
end
