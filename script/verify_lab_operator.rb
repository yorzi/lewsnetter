# frozen_string_literal: true

require "nokogiri"

def add_existing_user(id, email, password)
  unsaved_user = User.new(email: email, password: password)
  # Direct insertion is only used with the canary's in-memory SQLite files. It
  # simulates an account that had existed before the guard was installed.
  User.insert_all!([{id: id, email: email, encrypted_password: unsaved_user.encrypted_password, first_name: "Lab", last_name: "Canary"}])
  User.find_by!(id: id)
end

def web_session
  ActionDispatch::Integration::Session.new(Rails.application).tap do |session|
    session.host! URI(ENV.fetch("BASE_URL")).host
    session.https!
  end
end

def sign_in(session, email, password)
  session.get("/users/sign_in")
  csrf = Nokogiri::HTML(session.response.body).at_css('meta[name="csrf-token"]')["content"]
  session.post("/users/sign_in", params: {user: {email: email, password: password}}, headers: {
    "X-CSRF-Token" => csrf, "Origin" => ENV.fetch("BASE_URL"), "Referer" => "#{ENV.fetch("BASE_URL")}/users/sign_in"
  })
  session.get("/account")
  session.request.env.fetch("warden").user
end

abort "Expected an empty isolated canary database" if User.exists? || Invitation.exists?
password = SecureRandom.urlsafe_base64(32)
operator = add_existing_user(LabOperatorOnly::OPERATOR_ID, LabOperatorOnly::OPERATOR_EMAIL, password)
operator.create_default_team
outsider = add_existing_user(operator.id + 1, "other-operator@example.test", password)
abort "Canary outsider should have a valid password" unless outsider.valid_password?(password)

attempt = User.new(email: "new-member@example.test", password: password)
abort "Ordinary registration was allowed" if attempt.save
abort "A validation-skipping registration was allowed" if attempt.save(validate: false)
attempted_rename = User.find_by!(id: operator.id)
attempted_rename.email = "rename@example.test"
abort "Allowlisted operator could change login identity" if attempted_rename.save(validate: false)
abort "An invitation was created" if Invitation.new.save(validate: false)

application = Platform::Application.create!(name: "Canary OAuth client", team: operator.current_team,
  redirect_uri: "urn:ietf:wg:oauth:2.0:oob", scopes: "mcp:read")
agent = application.user
abort "OAuth application provisioning lost its internal principal" unless agent&.persisted? && agent.platform_agent_of_id == application.id
abort "Internal principal could log in" if agent.active_for_authentication?
abort "Internal principal bearer token was accepted" if application.access_tokens.any? { |token| token.acceptable?(nil) }

[Doorkeeper::AccessToken, Platform::AccessToken].each do |model|
  abort "Operator token access was blocked" unless model.new(resource_owner_id: operator.id, created_at: Time.current).acceptable?(nil)
  abort "Outsider token access was allowed" if model.new(resource_owner_id: outsider.id, created_at: Time.current).acceptable?(nil)
  abort "Accountless token access was allowed" if model.new(created_at: Time.current).acceptable?(nil)
end

session = web_session
session.get("/users/sign_up")
abort "Public signup was available" unless session.response.redirect? && session.response.location.include?("signup_disabled=1")
session.get("/account/invitations/canary/accept")
abort "Invitation acceptance was available (HTTP #{session.response.status})" unless session.response.status == 403
abort "Outsider with valid credentials signed in" if sign_in(web_session, outsider.email, password)
abort "The allowed operator could not sign in" unless sign_in(web_session, operator.email, password)&.id == operator.id

puts "Operator login allowed; nonoperator password sign-in, signup, invitations and unrelated bearer tokens blocked"
