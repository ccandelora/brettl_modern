require "test_helper"

class MemberAccountCreationTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  self.fixture_table_names = []

  def member_attributes(email)
    { email: email, password: "member-password", sex: "Other", membership_type: "Full Member" }
  end

  test "public signup has neither a form nor a creation route" do
    routes = Rails.application.routes
    assert_raises(ActionController::RoutingError) { routes.recognize_path("/users/sign_up", method: :get) }
    assert_raises(ActionController::RoutingError) { routes.recognize_path("/users", method: :post) }
  end

  test "visitors and ordinary members cannot create users through the admin form" do
    params = { user: member_attributes("new@example.org") }
    assert_no_difference("User.count") { post admin_users_path, params: params }
    assert_redirected_to new_user_session_path

    sign_in User.create!(member_attributes("member@example.org").merge(confirmed_at: Time.current))
    assert_no_difference("User.count") { post admin_users_path, params: params }
    assert_redirected_to root_path
  end

  test "admins can create confirmed members" do
    admin = User.create!(member_attributes("admin@example.org").merge(role: 2, confirmed_at: Time.current))
    sign_in admin, scope: :user
    assert_difference("User.count", 1) do
      post admin_users_path, params: { user: member_attributes("new@example.org") }
    end
    member = User.find_by!(email: "new@example.org")
    assert_redirected_to admin_user_path(member)
    assert_predicate member, :confirmed?
  end
end
