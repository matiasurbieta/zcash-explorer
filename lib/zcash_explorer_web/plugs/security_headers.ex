defmodule ZcashExplorerWeb.Plugs.SecurityHeaders do
  @moduledoc """
  The CSP and referrer policy on every response: pages, the API, unknown
  paths and errors. Phoenix renders an error from the conn the Endpoint was
  first given, so a plug in the Endpoint's list would miss errors raised
  before the router (a malformed query string is a 400); this wraps the
  Endpoint's call/2 instead (`@before_compile` after `use Phoenix.Endpoint`).
  """

  # Everything a page loads comes from this origin; QR codes and icons are
  # inline SVG, so no data: images.
  @headers %{
    "content-security-policy" =>
      "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; " <>
        "img-src 'self'; font-src 'self'; connect-src 'self'; object-src 'none'; " <>
        "base-uri 'none'; form-action 'self'; frame-ancestors 'self'",
    "referrer-policy" => "same-origin"
  }

  def put(conn), do: Phoenix.Controller.put_secure_browser_headers(conn, @headers)

  @doc "The two headers, as the privacy statement prints them."
  def headers, do: @headers

  defmacro __before_compile__(_env) do
    quote do
      defoverridable call: 2
      def call(conn, opts), do: super(ZcashExplorerWeb.Plugs.SecurityHeaders.put(conn), opts)
    end
  end
end
