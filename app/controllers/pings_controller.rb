# The ping URLs that heartbeats' servers call. Public: the token in the path
# is the only credential, so there's no session and no CSRF token.
#
#   GET or POST /ping/<token>       all is well            200 "ok"
#   POST /ping/<token>/fail         something is wrong;    200 "ok"
#                                   the plain-text body says what
#   unknown or replaced token                              404
#   body over 10 KB                                        413
#   more than one request a second for one token           429
#
# The body is read raw and never parsed as form data, so `curl -d "disk 91 %
# full"` works. The token is kept out of the request log (see
# config/initializers/pings.rb).
class PingsController < ActionController::API
  MAX_BODY_BYTES = 10.kilobytes
  MAX_MESSAGE_LENGTH = 500

  def create
    ping
  end

  def failure
    ping(failure: true)
  end

  def not_found
    head :not_found
  end

  private
    def ping(failure: false)
      check = Check.find_by_ping_token(request.path_parameters[:token])
      return head :not_found unless check

      if failure
        body = read_body
        return head :content_too_large unless body
      end

      return head :too_many_requests unless Check.claim_ping_slot(check.id)

      check.ping!(failure ? message_from(body) : nil)
      render plain: "ok"
    end

    # The body, or nil if it's over the limit.
    def read_body
      return if request.content_length.to_i > MAX_BODY_BYTES

      body = request.body.read(MAX_BODY_BYTES + 1).to_s
      body unless body.bytesize > MAX_BODY_BYTES
    end

    # Control characters (line breaks too) become spaces; then the first 500
    # characters.
    def message_from(body)
      text = body.dup.force_encoding(Encoding::UTF_8).scrub("?").gsub(/[[:cntrl:]]+/, " ").squeeze(" ").strip
      text.presence&.slice(0, MAX_MESSAGE_LENGTH)&.strip || "Failure reported, without a reason"
    end
end
