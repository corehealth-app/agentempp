import Foundation
import Testing

@testable import BodyFlow

/// C3 (paridade com o WhatsApp): the trash next to the pencil. One food leaves
/// the meal (`remove`), its undo returns the exact row (`undo_remove`); the
/// last food never leaves this way (`last_item`). Built on the real public
/// meal-edit fixtures, with only the fields the server adds for v5.
@Suite("Remove one food from a meal, with undo (C3)")
struct ConversationMealItemRemovalTests {
  static func fixtures() throws -> [String: Any] {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent(
      "Fixtures/ConversationMealEditPublicFixtures.json")
    return try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
  }

  /// The fixture group as v5: placement + removal actions, two foods.
  static func groupV5(removeAllowed: Bool = true) throws -> [String: Any] {
    var group = (try fixtures()["group"] as! [String: Any])["data"] as! [String: Any]
    group["schema"] = "conversation.meal-group.v5"
    var current = group["current"] as! [String: Any]
    var items = current["items"] as! [[String: Any]]
    var second = items[0]
    second["id"] = "10000000-0000-4000-8000-0000000000aa"
    second["food_name"] = "pão francês"
    items.append(second)
    current["items"] = items
    group["current"] = current
    var actions = group["actions"] as! [String: Any]
    actions["change_placement"] = ["allowed": true]
    actions["undo_placement"] = ["allowed": false, "reason": "no_save_to_undo"]
    actions["remove_item"] =
      removeAllowed ? ["allowed": true] : ["allowed": false, "reason": "last_item"]
    actions["undo_remove"] = ["allowed": false, "reason": "no_removal_to_undo"]
    group["actions"] = actions
    return group
  }

  @Test("A v5 group offers the trash; v1 never does")
  func groupActions() throws {
    let group = try ConversationMealGroupSnapshot(
      data: JSONSerialization.data(withJSONObject: Self.groupV5()))
    #expect(group.actions.removeItem?.allowed == true)
    #expect(group.actions.undoRemove?.reason == .noRemovalToUndo)
    #expect(group.current?.items.count == 2)

    let last = try ConversationMealGroupSnapshot(
      data: JSONSerialization.data(withJSONObject: Self.groupV5(removeAllowed: false)))
    #expect(last.actions.removeItem?.reason == .lastItem)

    let v1 = (try Self.fixtures()["group"] as! [String: Any])["data"] as! [String: Any]
    let old = try ConversationMealGroupSnapshot(data: JSONSerialization.data(withJSONObject: v1))
    #expect(old.actions.removeItem == nil)
  }

  @Test("v5 actions are exact: missing or extra keys are refused")
  func exactActions() throws {
    var missing = try Self.groupV5()
    var actions = missing["actions"] as! [String: Any]
    actions.removeValue(forKey: "undo_remove")
    missing["actions"] = actions
    #expect(throws: (any Error).self) {
      try ConversationMealGroupSnapshot(data: JSONSerialization.data(withJSONObject: missing))
    }
    var v3 = try Self.groupV5()
    v3["schema"] = "conversation.meal-group.v3"
    #expect(throws: (any Error).self) {
      try ConversationMealGroupSnapshot(data: JSONSerialization.data(withJSONObject: v3))
    }
  }

  static func receipt(_ kind: String, mutate: (inout [String: Any]) -> Void = { _ in }) throws
    -> [String: Any]
  {
    var r = ((try fixtures()["saved"] as! [String: Any])["data"] as! [String: Any])["receipt"]
      as! [String: Any]
    r["kind"] = kind
    switch kind {
    case "item_removed":
      r["new_item_ids"] = []
      r["next_record_id"] = NSNull()
    default:
      r["revision"] = 2
      r["removed_item_ids"] = []
      r["undo_expires_at"] = NSNull()
      r["target_operation_id"] = "10000000-0000-4000-8000-000000000079"
    }
    mutate(&r)
    return r
  }

  @Test("item_removed and item_remove_undone receipts decode with their rules")
  func receipts() throws {
    let removed = try JSONDecoder().decode(
      ConversationMealEditEffectSnapshot.self,
      from: JSONSerialization.data(withJSONObject: Self.receipt("item_removed")))
    #expect(removed.kind == .itemRemoved && removed.removedItemIDs.count == 1)
    let undone = try JSONDecoder().decode(
      ConversationMealEditEffectSnapshot.self,
      from: JSONSerialization.data(withJSONObject: Self.receipt("item_remove_undone")))
    #expect(undone.kind == .itemRemoveUndone && undone.nextRecordID == undone.newItemIDs.first)

    // A removal that also adds a food, or whose undo window is not 5 minutes, is refused.
    for bad in [
      try Self.receipt("item_removed") { $0["new_item_ids"] = ["10000000-0000-4000-8000-000000000081"] },
      try Self.receipt("item_removed") { $0["undo_expires_at"] = "2026-11-04T12:11:00.123456+00:00" },
      try Self.receipt("item_remove_undone") { $0["target_operation_id"] = NSNull() },
    ] {
      #expect(throws: (any Error).self) {
        try JSONDecoder().decode(
          ConversationMealEditEffectSnapshot.self, from: JSONSerialization.data(withJSONObject: bad))
      }
    }
  }

  @Test("The remove and undo bodies are exact and survive a restore")
  func wireBodies() throws {
    let group = try ConversationMealGroupSnapshot(
      data: JSONSerialization.data(withJSONObject: Self.groupV5()))
    let record = try #require(group.current?.items.last?.id)
    for action in [
      ConversationMealEditOperation.Action.remove(recordID: record),
      .undoRemove(targetOperationID: UUID(uuidString: "10000000-0000-4000-8000-000000000079")!),
    ] {
      let op = try ConversationMealEditOperation(
        ownerID: group.ownerID, commandID: group.commandID,
        originalInputHash: group.originalInputHash, epoch: group.epoch,
        expectedRevision: group.revision,
        expectedVersion: try #require(group.current?.expectedVersion), action: action)
      let body = try #require(
        JSONSerialization.jsonObject(with: op.wireBody) as? [String: Any])
      switch action {
      case .remove:
        #expect(body["kind"] as? String == "remove")
        #expect(body["record_id"] as? String == record.uuidString.lowercased())
        #expect(Set(body.keys) == ["schema", "expected_revision", "expected_version", "kind", "record_id"])
      default:
        #expect(body["kind"] as? String == "undo_remove")
        #expect(
          Set(body.keys)
            == ["schema", "expected_revision", "expected_version", "kind", "target_operation_id"])
      }
      let restored = try ConversationMealEditOperation(
        ownerID: op.ownerID, commandID: op.commandID, originalInputHash: op.originalInputHash,
        epoch: op.epoch, operationID: op.operationID, wireBody: op.wireBody)
      #expect(restored.operationInputHash == op.operationInputHash)
    }
  }
}
