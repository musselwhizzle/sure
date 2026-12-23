require "test_helper"

class SimplefinAccount::Transactions::ProcessorMergeTest < ActiveSupport::TestCase
  setup do
    @account = accounts(:depository)
    item = SimplefinItem.create!(
      family: families(:dylan_family),
      name: "Test SimpleFIN Bank",
      access_url: "https://example.com/access_token"
    )
    @simplefin_account = SimplefinAccount.create!(
      simplefin_item: item,
      name: "SF Checking",
      account_id: "sf_merge_1",
      account_type: "checking",
      currency: "USD",
      current_balance: 1000,
      available_balance: 1000,
      account: @account,
      raw_transactions_payload: [
        row("PENDING", amount: "-20.00", date: 3.days.ago, pending: true),
        row("POSTED", amount: "-24.00", date: 1.day.ago, pending: false)
      ]
    )
    Setting.stubs(:syncs_include_pending).returns(true)
  end

  test "a merged pending transaction stays merged on later syncs" do
    sync
    merge_pending_into_posted

    assert_no_difference "@account.entries.count" do
      2.times { sync }
    end

    assert_nil entry_for("PENDING")
    assert_equal 24, entry_for("POSTED").amount
  end

  test "a merge does not hold back other new transactions" do
    sync
    merge_pending_into_posted

    @simplefin_account.update!(
      raw_transactions_payload: @simplefin_account.raw_transactions_payload +
        [ row("OTHER", amount: "-20.00", date: Time.current, pending: true) ]
    )

    assert_difference "@account.entries.count", 1 do
      sync
    end
    assert entry_for("OTHER")
  end

  private
    def sync
      with_env_overrides SIMPLEFIN_INCLUDE_PENDING: nil do
        SimplefinAccount::Transactions::Processor.new(@simplefin_account.reload).process
      end
    end

    def entry_for(id)
      @account.entries.find_by(external_id: "simplefin_#{id}", source: "simplefin")
    end

    def merge_pending_into_posted
      pending = entry_for("PENDING").transaction
      pending.update!(extra: pending.extra.merge(
        "potential_posted_match" => { "entry_id" => entry_for("POSTED").id, "dismissed" => false }
      ))
      assert pending.merge_with_duplicate!
    end

    def row(id, amount:, date:, pending:)
      {
        "id" => id,
        "amount" => amount,
        "description" => "Corner Cafe",
        "payee" => "Corner Cafe",
        "posted" => pending ? 0 : date.to_i,
        "transacted_at" => date.to_i,
        "pending" => pending
      }
    end
end
