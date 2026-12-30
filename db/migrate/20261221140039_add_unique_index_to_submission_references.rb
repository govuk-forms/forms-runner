class AddUniqueIndexToSubmissionReferences < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def change
    add_index :submissions, :reference, algorithm: :concurrently, unique: true, where: "created_at > '2026-12-06T20:00Z'"
  end
end
