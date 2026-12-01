import Foundation

/// GraphQL documents. One query per screen.
enum Queries {
    static let prSummaryFragment = """
    fragment PRSummary on PullRequest {
      id number title url state isDraft createdAt updatedAt
      author { login avatarUrl }
      repository { nameWithOwner }
      headRefName baseRefName additions deletions reviewDecision
      comments { totalCount }
      reviewThreads(first: 100) { nodes { isResolved } }
      commits(last: 1) { nodes { commit { statusCheckRollup { state } } } }
    }
    """

    static let viewer = """
    query { viewer { login name avatarUrl } }
    """

    static let viewerRepositories = """
    query($after: String) {
      viewer {
        repositories(first: 100, after: $after,
                     affiliations: [OWNER, ORGANIZATION_MEMBER, COLLABORATOR],
                     ownerAffiliations: [OWNER, ORGANIZATION_MEMBER, COLLABORATOR],
                     orderBy: { field: PUSHED_AT, direction: DESC }) {
          pageInfo { hasNextPage endCursor }
          nodes {
            nameWithOwner description isPrivate isArchived isFork stargazerCount pushedAt
            owner { login avatarUrl }
          }
        }
      }
    }
    """

    static let repoOverview = """
    query($owner: String!, $name: String!) {
      repository(owner: $owner, name: $name) {
        id nameWithOwner name description url homepageUrl isPrivate isFork isArchived
        stargazerCount forkCount viewerHasStarred pushedAt updatedAt sshUrl
        owner { login avatarUrl }
        licenseInfo { spdxId name }
        primaryLanguage { name color }
        languages(first: 10, orderBy: { field: SIZE, direction: DESC }) {
          totalSize
          edges { size node { name color } }
        }
        repositoryTopics(first: 12) { nodes { topic { name } } }
        defaultBranchRef {
          name
          target {
            ... on Commit {
              history(first: 10) {
                nodes {
                  oid abbreviatedOid messageHeadline committedDate url
                  author { name avatarUrl user { login } }
                  statusCheckRollup { state }
                }
              }
            }
          }
        }
        latestRelease { tagName name publishedAt url }
        releases { totalCount }
        pullRequests(states: OPEN, first: 30, orderBy: { field: UPDATED_AT, direction: DESC }) {
          totalCount
          nodes { ...PRSummary }
        }
      }
    }
    """ + prSummaryFragment

    /// Merged and closed PRs, most recently updated first.
    static let closedPullRequests = """
    query($owner: String!, $name: String!, $after: String) {
      repository(owner: $owner, name: $name) {
        pullRequests(states: [MERGED, CLOSED], first: 50, after: $after, orderBy: { field: UPDATED_AT, direction: DESC }) {
          totalCount
          pageInfo { hasNextPage endCursor }
          nodes { ...PRSummary }
        }
      }
    }
    """ + prSummaryFragment

    static let stargazers = """
    query($owner: String!, $name: String!, $after: String) {
      repository(owner: $owner, name: $name) {
        stargazers(first: 100, after: $after, orderBy: { field: STARRED_AT, direction: DESC }) {
          pageInfo { hasNextPage endCursor }
          edges { starredAt }
        }
      }
    }
    """

    /// GitHub returns every emoji, at zero when nobody used it; the first reactors name the pill's tooltip.
    /// `viewerCanReact` is false on locked conversations and on comments of a pending review.
    static let reactionGroups = """
    viewerCanReact reactionGroups { content viewerHasReacted reactors(first: 10) { totalCount nodes { ... on Actor { login } } } }
    """

    static let pullRequestDetail = """
    query($owner: String!, $name: String!, $number: Int!) {
      repository(owner: $owner, name: $name) {
        pullRequest(number: $number) {
          ...PRSummary
          body \(reactionGroups) headRefOid changedFiles mergeable mergeStateStatus viewerDidAuthor merged
          viewerCanUpdate viewerCanDeleteHeadRef headRef { id } headRepository { id }
          repository { nameWithOwner mergeCommitAllowed squashMergeAllowed rebaseMergeAllowed }
          reviewRequests(first: 10) {
            nodes { requestedReviewer { __typename ... on User { login avatarUrl } ... on Team { name slug } ... on Bot { login avatarUrl } } }
          }
          reviews(first: 100) {
            nodes { id author { login avatarUrl } state body submittedAt createdAt url viewerCanUpdate \(reactionGroups) }
          }
          reviewThreads(first: 100) {
            nodes {
              id isResolved isOutdated path line originalLine startLine originalStartLine diffSide
              viewerCanResolve viewerCanUnresolve viewerCanReply
              resolvedBy { login }
              comments(first: 60) {
                nodes {
                  id author { login avatarUrl } body createdAt url diffHunk outdated viewerCanUpdate
                  pullRequestReview { id } \(reactionGroups)
                }
              }
            }
          }
          timelineItems(first: 100, itemTypes: [ISSUE_COMMENT, PULL_REQUEST_COMMIT, HEAD_REF_FORCE_PUSHED_EVENT,
                                                 MERGED_EVENT, CLOSED_EVENT, REOPENED_EVENT, READY_FOR_REVIEW_EVENT,
                                                 HEAD_REF_DELETED_EVENT, HEAD_REF_RESTORED_EVENT]) {
            nodes {
              __typename
              ... on IssueComment { id author { login avatarUrl } body createdAt url viewerCanUpdate \(reactionGroups) }
              ... on PullRequestCommit {
                id
                commit {
                  oid abbreviatedOid messageHeadline committedDate url
                  author { name avatarUrl user { login } }
                  statusCheckRollup { state }
                }
              }
              ... on HeadRefForcePushedEvent { id createdAt actor { login avatarUrl } beforeCommit { abbreviatedOid } afterCommit { abbreviatedOid } }
              ... on MergedEvent { id createdAt actor { login avatarUrl } }
              ... on ClosedEvent { id createdAt actor { login avatarUrl } }
              ... on ReopenedEvent { id createdAt actor { login avatarUrl } }
              ... on ReadyForReviewEvent { id createdAt actor { login avatarUrl } }
              ... on HeadRefDeletedEvent { id createdAt actor { login avatarUrl } }
              ... on HeadRefRestoredEvent { id createdAt actor { login avatarUrl } }
            }
          }
          lastCommit: commits(last: 1) {
            nodes {
              commit {
                oid
                statusCheckRollup {
                  state
                  contexts(first: 100) {
                    nodes {
                      __typename
                      ... on CheckRun {
                        name status conclusion detailsUrl startedAt completedAt
                        checkSuite { workflowRun { workflow { name } } }
                      }
                      ... on StatusContext { context state description targetUrl createdAt }
                    }
                  }
                }
              }
            }
          }
        }
      }
    }
    """ + prSummaryFragment

    static let searchPullRequests = """
    query($q: String!) {
      search(query: $q, type: ISSUE, first: 100) {
        issueCount
        nodes { ...PRSummary }
      }
    }
    """ + prSummaryFragment

    static let searchPullRequestPage = """
    query($q: String!, $after: String) {
      search(query: $q, type: ISSUE, first: 50, after: $after) {
        totalCount: issueCount
        pageInfo { hasNextPage endCursor }
        nodes { ...PRSummary }
      }
    }
    """ + prSummaryFragment

    /// Builds an aliased query fetching sidebar info for many repos at once.
    static func repoSummaries(_ repos: [String]) -> String {
        var body = ""
        for (i, full) in repos.enumerated() {
            let parts = full.split(separator: "/")
            guard parts.count == 2, parts.allSatisfy({ $0.allSatisfy(\.isSafeRepoChar) }) else { continue }
            body += """
            r\(i): repository(owner: "\(parts[0])", name: "\(parts[1])") {
              nameWithOwner stargazerCount owner { avatarUrl } pullRequests(states: OPEN) { totalCount }
            }

            """
        }
        return "query {\n\(body)}"
    }

    // MARK: Mutations

    static let addReply = """
    mutation($thread: ID!, $body: String!) {
      addPullRequestReviewThreadReply(input: { pullRequestReviewThreadId: $thread, body: $body }) { comment { id } }
    }
    """

    static let addReaction = """
    mutation($subject: ID!, $content: ReactionContent!) {
      addReaction(input: { subjectId: $subject, content: $content }) { clientMutationId }
    }
    """

    static let removeReaction = """
    mutation($subject: ID!, $content: ReactionContent!) {
      removeReaction(input: { subjectId: $subject, content: $content }) { clientMutationId }
    }
    """

    static let updateIssueComment = """
    mutation($id: ID!, $body: String!) { updateIssueComment(input: { id: $id, body: $body }) { issueComment { id } } }
    """

    /// Also edits a comment of the pending review.
    static let updateReviewComment = """
    mutation($id: ID!, $body: String!) {
      updatePullRequestReviewComment(input: { pullRequestReviewCommentId: $id, body: $body }) { pullRequestReviewComment { id } }
    }
    """

    static let updateReview = """
    mutation($id: ID!, $body: String!) {
      updatePullRequestReview(input: { pullRequestReviewId: $id, body: $body }) { pullRequestReview { id } }
    }
    """

    static let resolveThread = """
    mutation($thread: ID!) { resolveReviewThread(input: { threadId: $thread }) { thread { id isResolved } } }
    """

    static let unresolveThread = """
    mutation($thread: ID!) { unresolveReviewThread(input: { threadId: $thread }) { thread { id isResolved } } }
    """

    static let addComment = """
    mutation($subject: ID!, $body: String!) { addComment(input: { subjectId: $subject, body: $body }) { clientMutationId } }
    """

    /// Without an `event` the review stays pending, visible only to the viewer, until it is submitted.
    /// `threads` optionally opens it with line comments.
    static let startReview = """
    mutation($pr: ID!, $commit: GitObjectID, $threads: [DraftPullRequestReviewThread!]) {
      addPullRequestReview(input: { pullRequestId: $pr, commitOID: $commit, threads: $threads }) { pullRequestReview { id } }
    }
    """

    /// `startLine` and `startSide` only for a comment on several lines.
    static let addReviewThread = """
    mutation($review: ID!, $path: String!, $line: Int!, $side: DiffSide!, $startLine: Int, $startSide: DiffSide, $body: String!) {
      addPullRequestReviewThread(input: { pullRequestReviewId: $review, path: $path, line: $line, side: $side,
                                          startLine: $startLine, startSide: $startSide, body: $body }) {
        thread { id }
      }
    }
    """

    static let submitReview = """
    mutation($review: ID!, $event: PullRequestReviewEvent!, $body: String) {
      submitPullRequestReview(input: { pullRequestReviewId: $review, event: $event, body: $body }) { pullRequestReview { id } }
    }
    """

    static let deleteReview = """
    mutation($review: ID!) { deletePullRequestReview(input: { pullRequestReviewId: $review }) { clientMutationId } }
    """

    static let deleteReviewComment = """
    mutation($id: ID!) { deletePullRequestReviewComment(input: { id: $id }) { clientMutationId } }
    """

    static let merge = """
    mutation($pr: ID!, $method: PullRequestMergeMethod!) {
      mergePullRequest(input: { pullRequestId: $pr, mergeMethod: $method }) { pullRequest { id merged } }
    }
    """

    static let markReadyForReview = """
    mutation($pr: ID!) { markPullRequestReadyForReview(input: { pullRequestId: $pr }) { pullRequest { id isDraft } } }
    """

    static let convertToDraft = """
    mutation($pr: ID!) { convertPullRequestToDraft(input: { pullRequestId: $pr }) { pullRequest { id isDraft } } }
    """

    /// Who a review can be requested from: a page of the users with access to the repo (optionally filtered by
    /// login or name), plus on the first page GitHub's suggestions for the PR and the organization's teams. Teams
    /// sit under a top-level `organization` so that a user-owned repo, or a token without `read:org`, only nulls them.
    static let reviewerCandidates = """
    query($owner: String!, $name: String!, $number: Int!, $query: String, $after: String, $firstPage: Boolean!) {
      repository(owner: $owner, name: $name) {
        pullRequest(number: $number) @include(if: $firstPage) {
          suggestedReviewers { reviewer { id login name avatarUrl } }
        }
        assignableUsers(first: 100, query: $query, after: $after) {
          pageInfo { hasNextPage endCursor }
          nodes { id login name avatarUrl }
        }
      }
      organization(login: $owner) @include(if: $firstPage) {
        teams(first: 100, query: $query, orderBy: { field: NAME, direction: ASC }) { nodes { id name slug } }
      }
    }
    """

    /// Adds reviewers without touching the ones already requested.
    static let requestReviews = """
    mutation($pr: ID!, $users: [ID!], $teams: [ID!]) {
      requestReviews(input: { pullRequestId: $pr, userIds: $users, teamIds: $teams, union: true }) { clientMutationId }
    }
    """

    static let deleteRef = """
    mutation($ref: ID!) { deleteRef(input: { refId: $ref }) { clientMutationId } }
    """

    /// Recreates a deleted head branch at the PR's last commit, like GitHub's "Restore branch".
    static let restoreRef = """
    mutation($repo: ID!, $name: String!, $oid: GitObjectID!) {
      createRef(input: { repositoryId: $repo, name: $name, oid: $oid }) { ref { id } }
    }
    """

    /// What the "new pull request" form needs: a page of branches (optionally filtered by name), plus on the first
    /// page the PR template and the latest PRs to tell which branches already have one. Asking each branch for its
    /// PRs instead triples the time per page. GitHub ignores the commit-date order for branches, so callers sort.
    static let newPullRequestContext = """
    query($owner: String!, $name: String!, $query: String, $after: String, $firstPage: Boolean!) {
      repository(owner: $owner, name: $name) {
        id
        defaultBranchRef { name }
        pullRequestTemplates @include(if: $firstPage) { body }
        pullRequests(first: 100, orderBy: { field: CREATED_AT, direction: DESC }) @include(if: $firstPage) {
          nodes { number state headRefName }
        }
        refs(refPrefix: "refs/heads/", first: 100, query: $query, after: $after) {
          pageInfo { hasNextPage endCursor }
          nodes {
            name
            target { ... on Commit { committedDate messageHeadline author { user { login } } } }
          }
        }
      }
    }
    """

    static let createPullRequest = """
    mutation($repo: ID!, $base: String!, $head: String!, $title: String!, $body: String, $draft: Boolean) {
      createPullRequest(input: { repositoryId: $repo, baseRefName: $base, headRefName: $head,
                                 title: $title, body: $body, draft: $draft }) {
        pullRequest { number }
      }
    }
    """

    static let addStar = """
    mutation($id: ID!) { addStar(input: { starrableId: $id }) { starrable { stargazerCount } } }
    """

    static let removeStar = """
    mutation($id: ID!) { removeStar(input: { starrableId: $id }) { starrable { stargazerCount } } }
    """
}

private extension Character {
    var isSafeRepoChar: Bool { isLetter || isNumber || self == "-" || self == "_" || self == "." }
}
