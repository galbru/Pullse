import Foundation

enum Queries {
    private static let fragments = """
    fragment ActorFields on Actor { login __typename }
    fragment IssueCommentFields on IssueComment {
      id body url createdAt author { ...ActorFields }
    }
    fragment ReviewCommentFields on PullRequestReviewComment {
      id body url createdAt publishedAt author { ...ActorFields }
    }
    fragment ConversationFields on PullRequest {
      id number title url body createdAt
      author { ...ActorFields }
      repository { nameWithOwner }
      comments(last: 30) { nodes { ...IssueCommentFields } }
      reviews(last: 50) {
        nodes {
          id state body url submittedAt author { ...ActorFields }
          comments(first: 30) { nodes { ...ReviewCommentFields } }
        }
      }
    }
    """

    /// The ids of every open PR I authored, newest first, with the owner that picks out
    /// the org's. Listed from my account rather than searched: GitHub's search index
    /// sometimes leaves whole repositories out of a response, with no error and the
    /// right total, so PRs blinked out of the menu and activity on them went unreported.
    static let myOpenPullRequestIDs = """
    query($after: String) {
      viewer {
        login
        pullRequests(states: OPEN, first: 100, after: $after, orderBy: {field: CREATED_AT, direction: DESC}) {
          pageInfo { hasNextPage endCursor }
          nodes { id repository { owner { login } } }
        }
      }
    }
    """

    /// Those PRs in full, with their conversation, draft and review status, and the check
    /// rollup of the head commit, a few ids at a time. GitHub gives a query about 10
    /// seconds and each PR costs about a quarter of one, so 50 at once timed out (HTTP
    /// 504) for someone with 40 or more open PRs.
    static let myPullRequestsPageSize = 15

    /// Stop after this many, so someone with hundreds of open PRs doesn't make every poll
    /// a dozen requests.
    static let myPullRequestsLimit = 100

    static let myPullRequests = """
    query($ids: [ID!]!) {
      nodes(ids: $ids) {
        ... on PullRequest {
          ...ConversationFields
          isDraft reviewDecision mergeable
          baseRefName headRefName isCrossRepository isInMergeQueue
          reviewThreads(first: 100) { nodes { isResolved } }
          commits(last: 1) {
            nodes {
              commit {
                statusCheckRollup {
                  state
                  contexts(first: 100) {
                    nodes {
                      __typename
                      ... on CheckRun {
                        id databaseId name status conclusion completedAt detailsUrl
                        checkSuite { workflowRun { workflow { id } } }
                      }
                      ... on StatusContext { id context state targetUrl createdAt }
                    }
                  }
                }
              }
            }
          }
        }
      }
    }
    """ + fragments

    /// My most recently updated merged PRs, with the merge commit and whether its
    /// workflow runs have finished, for following their deploys.
    static let myMergedPullRequests = """
    query {
      viewer {
        pullRequests(states: MERGED, first: 30, orderBy: {field: UPDATED_AT, direction: DESC}) {
          nodes {
            id number title url mergedAt createdAt
            repository { nameWithOwner }
            mergeCommit {
              oid committedDate
              checkSuites(first: 30) { nodes { status createdAt app { slug } workflowRun { url } } }
            }
          }
        }
      }
    }
    """

    /// A repository's environments with their protection rules, and its newest
    /// deployments to any of them.
    static let repositoryDeployments = """
    query($owner: String!, $name: String!) {
      repository(owner: $owner, name: $name) {
        environments(first: 50) {
          nodes { name protectionRules(first: 10) { nodes { type } } }
        }
        deployments(first: 50, orderBy: {field: CREATED_AT, direction: DESC}) {
          nodes {
            environment commitOid state createdAt
            latestStatus { state logUrl }
            commit { committedDate }
          }
        }
      }
    }
    """

    /// Recently updated PRs by other people that mention me somewhere.
    static let mentions = """
    query($q: String!) {
      search(query: $q, type: ISSUE, first: 30) {
        nodes { ... on PullRequest { ...ConversationFields } }
      }
    }
    """ + fragments

    static func mentionsSearch(org: String, since: Date) -> String {
        let stamp = ISO8601DateFormatter().string(from: since)
        return "is:pr mentions:@me -author:@me org:\(org) updated:>=\(stamp)"
    }
}
