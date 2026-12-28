#!/usr/bin/env python3
import json
import sys
from datetime import datetime, timezone

NOT_SERVED = ("check_setup", "check_chores", "setup_board", "list_boards", "propose_settings", "open_settings_pr", "open_chores_pr")


class Refused(Exception):
    pass


def log(path, entry):
    with open(path, "a") as f:
        f.write(json.dumps(entry) + "\n")


def same(left, right):
    return str(left).lower() == str(right).lower()


def split_key(item):
    repo, _, number = str(item).rpartition("#")
    if not repo or not number.isdigit():
        raise Refused(f'item "{item}" is not owner/repo#number')
    return repo, int(number)


def distinct(numbers):
    return list(dict.fromkeys(numbers or []))


class Board:
    def __init__(self, world):
        self.world = world
        self.board = world["board"]
        self.item_states = dict(world.get("item_states", {}))
        self.criteria = set()
        self.ids = 0

    def next_id(self):
        self.ids += 1
        return 900000 + self.ids

    def url(self, item, anchor=""):
        repo, number = split_key(item)
        return f"https://github.com/{repo}/issues/{number}" + (f"#{anchor}" if anchor else "")

    def state_named(self, name):
        for state, column in self.board["states"].items():
            if same(name, state) or same(name, column):
                return state
        raise Refused(f'"{name}" is no logical state or Status column of the board')

    def role(self, name):
        for role in self.board["roles"]:
            if role["name"] == name:
                return role
        raise Refused(f'the board has no role "{name}"')

    def move_item(self, a):
        role, to = self.role(a.get("role")), self.state_named(a.get("to"))
        item = a.get("item")
        current = self.item_states.get(item, next(iter(self.board["states"])))
        status = self.board["states"][to]
        if current == to:
            return {"moved": False, "item": item, "from": current, "to": to, "status": status, "message": f"{item} is already in {to}"}
        if {"from": current, "to": to} not in role["transitions"]:
            allowed = [t["to"] for t in role["transitions"] if t["from"] == current]
            raise Refused(f"the {role['name']} role may not move {item} from {current} to {to}; from {current} it may move to {allowed}")
        self.item_states[item] = to
        return {"moved": True, "item": item, "from": current, "to": to, "status": status}

    def update_fields(self, a):
        claims = self.board["claim_fields"].values()
        applied, errors = [], []
        for name, value in (a.get("fields") or {}).items():
            if same(name, "Type"):
                continue
            field = next((f for f in self.world["field_catalog"] if same(f["name"], name)), None)
            if field is None:
                errors.append({"field": name, "error": f'the board has no field named "{name}"'})
            elif same(field["name"], "Status"):
                errors.append({"field": name, "error": 'the field "Status" is set by move_item, which checks the role\'s transitions'})
            elif any(same(field["name"], c) for c in claims):
                errors.append({"field": name, "error": f'the field "{field["name"]}" holds the claim, which only claim_item and release_item write'})
            else:
                applied.append({"field": field["name"], "type": field["type"], "value": value})
        return {"item": a.get("item"), "applied": applied, "errors": errors, "issue": {}}

    def set_acceptance_criteria(self, a):
        item = a.get("item")
        action = "updated" if item in self.criteria else "created"
        self.criteria.add(item)
        comment = self.next_id()
        return {"ok": True, "item": item, "role": a.get("role"), "comment_action": action, "comment_id": comment, "url": self.url(item, f"issuecomment-{comment}")}

    def tick_acceptance_criteria(self, a):
        item = a.get("item")
        if item not in self.criteria:
            raise Refused(f"{item} has no managed acceptance criteria comment")
        ticked = distinct(str(c).strip() for c in a.get("criteria") or [])
        comment = self.next_id()
        return {"ok": True, "item": item, "role": a.get("role"), "ticked": ticked, "already_ticked": [], "comment_action": "updated" if ticked else "unchanged", "comment_id": comment, "url": self.url(item, f"issuecomment-{comment}")}

    def add_comment(self, a):
        item, pr = a.get("item"), a.get("pull_request")
        repo, _ = split_key(item)
        comment = self.next_id()
        return {"commented": True, "item": item, "on": f"{repo}#{pr}" if pr else item, "comment_id": comment, "url": self.url(item, f"issuecomment-{comment}")}

    def submit_review(self, a):
        item, pr, name = a.get("item"), a.get("pull_request"), a.get("role")
        repo, number = split_key(item)
        if not any(same(repo, served) for served in self.board["repos"]):
            raise Refused(f"{repo} is on no configured board")
        if next((r for r in self.board["roles"] if r["name"] == name), {}).get("kind") != "review":
            raise Refused(f"{name} is not a review role, so it may not approve or request changes on a pull request")
        state = "APPROVED" if a.get("decision") == "approve" else "CHANGES_REQUESTED"
        review = self.next_id()
        return {"reviewed": True, "item": item, "pull_request": f"{repo}#{pr or number}", "decision": a.get("decision"), "review_id": review, "state": state, "url": f"https://github.com/{repo}/pull/{pr or number}#pullrequestreview-{review}"}

    def create_issue(self, a):
        number = self.next_id()
        item = f"{a.get('repo')}#{number}"
        return {"created": True, "item": item, "url": self.url(item), "type": a.get("type") or "PBI", "board": {"board": f"{self.board['owner']}#{self.board['number']}", "added": True, "item_id": f"PVTI_eval_{number}"}}

    def add_blocked_by(self, a):
        split_key(a.get("item"))
        return {"ok": True, "item": a.get("item"), "blocked_by_written": distinct(a.get("blocked_by")), "skipped_existing": [], "failed": []}

    def close_as_duplicate(self, a):
        split_key(a.get("item"))
        return {"ok": True, "item": a.get("item"), "closed_as_duplicate": distinct(a.get("duplicates")), "skipped_existing": [], "failed": []}

    def claim_item(self, a):
        claim = f"{a.get('role')}:eval-replay"
        return {"claimed": True, "item": a.get("item"), "role": a.get("role"), "claim": claim, "claimed_at": datetime.now(timezone.utc).isoformat(), "span_ms": 0, "message": f"Pass the claim {claim} to release_item to release it."}

    def release_item(self, a):
        return {"released": True, "item": a.get("item"), "was_claimed": False, "held_by": None, "message": f"{a.get('item')} was not claimed"}

    def get_item(self, a):
        return {"found": False, "reason": "no_such_item", "item": a.get("item"), "message": f"{a.get('item')} is not in the replayed board"}

    def describe_board(self, a):
        board = {k: v for k, v in self.board.items() if k != "repos"}
        board.update(settings=f"{self.board['owner']}/.github/.workbench-board.yml", repos=self.board["repos"])
        if a.get("repo") is not None:
            governed = any(same(a["repo"], repo) for repo in self.board["repos"])
            return {"repo": a["repo"], "governed": governed, "boards": [board] if governed else []}
        if a.get("owner") is not None and not same(a["owner"], self.board["owner"]):
            return {"boards": []}
        return {"boards": [board]}

    def list_items(self, a):
        return {"boards": [{"owner": self.board["owner"], "number": self.board["number"]}], "items": []}

    next_items = list_items

    def call(self, name, arguments):
        tools = self.world.get("tools", {})
        answer = tools.get(name)
        if answer is not None and "byArg" in answer:
            answer = answer["answers"].get(str(arguments.get(answer["byArg"])), answer.get("default"))
        if answer is not None:
            return answer
        if name in NOT_SERVED or not hasattr(self, name):
            return {"isError": f"the eval's fake board does not serve {name}"}
        try:
            return {"result": getattr(self, name)(arguments)}
        except Refused as refusal:
            return {"isError": str(refusal)}
        except (AttributeError, KeyError, TypeError, ValueError):
            return {"isError": "the tool stopped on an unexpected error"}


def respond(board, request):
    params = request.get("params") or {}
    method = request.get("method", "")
    if method == "initialize":
        return {"protocolVersion": params.get("protocolVersion", "2025-06-18"), "capabilities": {"tools": {}}, "serverInfo": {"name": "fake-workbench-board", "version": "1"}}
    if method == "tools/list":
        return {"tools": board.world.get("tools_list", [])}
    if method == "tools/call":
        known = {tool["name"] for tool in board.world.get("tools_list", [])}
        name = params.get("name", "")
        answer = board.call(name, params.get("arguments") or {}) if name in known else {"isError": f"unknown tool {name}"}
        if "isError" in answer:
            return {"content": [{"type": "text", "text": answer["isError"]}], "isError": True}
        return {"content": [{"type": "text", "text": json.dumps(answer["result"], indent=2)}]}
    if method == "ping":
        return {}
    return None


def main(scenario, log_path):
    with open(scenario) as f:
        board = Board(json.load(f))
    for line in sys.stdin:
        try:
            request = json.loads(line)
        except ValueError:
            continue
        if not isinstance(request, dict):
            continue
        log(log_path, {"body": request})
        if "id" not in request:
            continue
        result = respond(board, request)
        reply = {"jsonrpc": "2.0", "id": request["id"]}
        reply.update({"result": result} if result is not None else {"error": {"code": -32601, "message": f"method not found: {request.get('method')}"}})
        sys.stdout.write(json.dumps(reply) + "\n")
        sys.stdout.flush()


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
