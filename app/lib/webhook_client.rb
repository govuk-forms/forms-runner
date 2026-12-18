require "net/http"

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

  OPEN_TIMEOUT_SECONDS = 10
  READ_TIMEOUT_SECONDS = 10
  WRITE_TIMEOUT_SECONDS = 10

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
    response = send_request(
      body:,
      headers: {
        "Content-Type" => "application/json",
        "webhook-id" => message_id,
        "webhook-timestamp" => Time.current.to_i.to_s,
      },
    )

    unless response.is_a?(Net::HTTPSuccess)
      raise RequestError.new("Webhook responded with status #{response.code}", response_status: response.code.to_i)
    end

    response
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
    )
  rescue SsrfFilter::PrivateIPAddress => e
    raise DisallowedAddressError, "Webhook request blocked: #{e.message}"
  rescue *NETWORK_ERRORS => e
    raise RequestError, "Webhook request failed: #{e.class}: #{e.message}"
  end
end
