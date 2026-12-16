require "net/http"
require "timeout"

class WebhookClient
  class RequestError < StandardError
    attr_reader :response_status

    def initialize(message = nil, response_status: nil)
      super(message)
      @response_status = response_status
    end
  end

  # Raised when the webhook URL's host only resolves to addresses we won't send requests to. It isn't a RequestError,
  # as retrying won't help.
  class DisallowedAddressError < StandardError; end

  # Receivers should respond as soon as they get a request and process it afterwards, so these are short.
  # OPEN_TIMEOUT_SECONDS is well under TOTAL_TIMEOUT_SECONDS so that if one of the host's addresses doesn't respond,
  # SsrfFilter has time to try another.
  OPEN_TIMEOUT_SECONDS = 2
  READ_TIMEOUT_SECONDS = 5
  WRITE_TIMEOUT_SECONDS = 5

  # Limits the whole request, including looking up the host, which SsrfFilter does with Resolv and no timeout. The
  # timeouts above only limit each step, and READ_TIMEOUT_SECONDS each read, so a slow webhook could take much longer
  # without this.
  TOTAL_TIMEOUT_SECONDS = 10

  NETWORK_ERRORS = [
    Timeout::Error,
    SystemCallError,
    SocketError,
    IOError,
    Net::ProtocolError,
    Net::HTTPBadResponse,
    Net::HTTPHeaderSyntaxError,
    OpenSSL::SSL::SSLError,
    SsrfFilter::UnresolvedHostname,
  ].freeze

  def initialize(url:)
    @uri = URI.parse(url)

    raise ArgumentError, "Webhook URL must use HTTPS" unless @uri.is_a?(URI::HTTPS)
  end

  def post(body:, message_id:)
    response = Timeout.timeout(TOTAL_TIMEOUT_SECONDS) do
      send_request(
        body:,
        headers: {
          "Content-Type" => "application/json",
          # Otherwise Net::HTTP asks for a compressed response and decompresses the body we discard, raising a
          # Zlib::Error if it's malformed
          "Accept-Encoding" => "identity",
          "webhook-id" => message_id,
          "webhook-timestamp" => Time.current.to_i.to_s,
        },
      )
    end

    unless response.is_a?(Net::HTTPSuccess)
      raise RequestError.new("Webhook responded with status #{response.code}", response_status: response.code.to_i)
    end

    response
  rescue Timeout::Error
    # send_request turns its own timeouts into RequestErrors, so this is only raised when the whole request takes too
    # long
    raise RequestError, "Webhook request took longer than #{TOTAL_TIMEOUT_SECONDS} seconds"
  end

private

  # SsrfFilter refuses to connect to private and reserved addresses, and connects to the address it checked, so the
  # host can't resolve to a different one when Net::HTTP looks it up again
  def send_request(body:, headers:)
    SsrfFilter.post(
      @uri.to_s,
      body:,
      headers:,
      scheme_whitelist: %w[https],
      # Return redirects as responses rather than following them
      max_redirects: 0,
      allow_unfollowed_redirects: true,
      http_options: {
        min_version: OpenSSL::SSL::TLS1_3_VERSION,
        verify_mode: OpenSSL::SSL::VERIFY_PEER,
        verify_hostname: true,
        open_timeout: OPEN_TIMEOUT_SECONDS,
        read_timeout: READ_TIMEOUT_SECONDS,
        write_timeout: WRITE_TIMEOUT_SECONDS,
      },
    ) do |response|
      # We only use the status, so read the body a chunk at a time and discard it, rather than letting Net::HTTP hold
      # all of it in memory.
      response.read_body { |_chunk| nil }
    end
  rescue SsrfFilter::PrivateIPAddress => e
    raise DisallowedAddressError, "Webhook request blocked: #{e.message}"
  rescue *NETWORK_ERRORS => e
    raise RequestError, "Webhook request failed: #{e.class}: #{e.message}"
  end
end
