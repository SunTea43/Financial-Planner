require "application_system_test_case"

class BrowserSessionResetTest < ApplicationSystemTestCase
  test "restablecer el navegador elimina la autenticacion y el almacenamiento" do
    login_as users(:one)
    report_path = report_balance_sheet_path(balance_sheets(:one))
    visit report_path
    assert_current_path report_path

    page.execute_script(<<~JS)
      window.localStorage.setItem("session_reset_test", "stored");
      window.sessionStorage.setItem("session_reset_test", "stored");
    JS

    Capybara.reset_sessions!
    visit report_path

    assert_current_path new_user_session_path
    assert_nil page.evaluate_script('window.localStorage.getItem("session_reset_test")')
    assert_nil page.evaluate_script('window.sessionStorage.getItem("session_reset_test")')
  end
end
