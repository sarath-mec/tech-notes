# Data-Level Security in OBIEE using Oracle Virtual Private Database (VPD)

*Project notes, 2013, cleaned up and generalized. Table and object names are illustrative.*

## The Problem

An OBIEE 11g reporting application served several audiences from one set of dashboards: internal users, regional teams, and external partners (third-party publishers) who could only see their own data.

- **Authentication** used OBIEE's *external table authentication*: a users table in the database holding each user's ID, display name, password and group.
- **Object-level security** (which dashboards and subject areas a user sees) was handled by groups in the OBIEE catalog.
- **Data-level security** (which rows a user sees) was originally implemented as **filters on groups in the RPD**. Every new partner or new combination of filter values meant editing the RPD, testing, and redeploying it.

The goal was to move data-level security out of the RPD so that granting access becomes a data change (a row in the users table), not a metadata deployment.

## What is VPD?

- Oracle Virtual Private Database lets you attach security policies to a table, view or synonym to control access at the row (and column) level.
- VPD dynamically appends a `WHERE` clause to every SQL statement issued against the protected object.
- Policies can apply to `SELECT`, `INSERT`, `UPDATE`, `INDEX` and `DELETE`. VPD does not filter DDL such as `TRUNCATE` or `ALTER TABLE`.
- Policies apply to every user, including the object owner, except `SYS` and users granted `EXEMPT ACCESS POLICY`.

For example, a user runs:

```sql
SELECT * FROM emp_table;
```

and the policy function rewrites it to:

```sql
SELECT * FROM emp_table WHERE emp_id = 159;
```

The predicate is usually driven by session information, through an **application context**:

```sql
SELECT * FROM emp_table WHERE emp_id = SYS_CONTEXT('USERENV', 'SESSION_USER');
```

OBIEE connects to the database with a single pooled account, so `SESSION_USER` is always the same. The OBIEE user therefore has to be passed into a custom application context on each query, which is the core of this design.

## Design

![VPD with OBIEE](vpd-obiee-flow.svg)

1. **Users table** gets one filter column per security dimension. `NULL` means "all values".
2. **Object-level security** stays in OBIEE: WebLogic groups → application roles → catalog groups decide which dashboards and subject areas a user sees.
3. **Data-level security** moves to the database: a VPD policy on each fact and dimension table that carries a filtered column.
4. **OBIEE passes the logged-in user** to the database before each query through a connection pool script, which loads that user's filter values into an application context. The policy function reads the context to build the predicate.

The RPD no longer contains any data filters; adding a partner or changing someone's access is an `UPDATE` on the users table.

## Implementation

### 1. Users table

```sql
CREATE TABLE bi_users (
  user_id          VARCHAR2(100) PRIMARY KEY,
  display_name     VARCHAR2(200),
  password_hash    VARCHAR2(200),
  group_name       VARCHAR2(100),     -- drives object-level security in OBIEE
  log_level        NUMBER DEFAULT 0,
  enable_flag      CHAR(1) DEFAULT 'Y',
  creation_date    DATE DEFAULT SYSDATE,
  publisher_filter VARCHAR2(1000),    -- comma-separated publisher IDs; NULL = all publishers
  customer_group   VARCHAR2(1000)     -- comma-separated customer groups; NULL = all groups
);
```

Partner users get a `publisher_filter`; internal and regional users leave it `NULL` and are restricted by `customer_group` instead. Partner managers and administrators have `NULL` in both and see everything.

### 2. Application context and policy package

```sql
CREATE OR REPLACE CONTEXT bi_sec_ctx USING bi_sec_ctx_pkg;

CREATE OR REPLACE PACKAGE bi_sec_ctx_pkg IS
  PROCEDURE set_user(p_user_id IN VARCHAR2);
  FUNCTION publisher_policy(p_schema IN VARCHAR2, p_object IN VARCHAR2) RETURN VARCHAR2;
END bi_sec_ctx_pkg;
/

CREATE OR REPLACE PACKAGE BODY bi_sec_ctx_pkg IS

  -- Called by OBIEE before every query: load the user's filters into the context
  PROCEDURE set_user(p_user_id IN VARCHAR2) IS
  BEGIN
    DBMS_SESSION.CLEAR_ALL_CONTEXT('bi_sec_ctx');  -- pooled connections are reused
    FOR r IN (SELECT publisher_filter, customer_group
                FROM bi_users
               WHERE user_id = p_user_id
                 AND enable_flag = 'Y') LOOP
      DBMS_SESSION.SET_CONTEXT('bi_sec_ctx', 'user_id', p_user_id);
      DBMS_SESSION.SET_CONTEXT('bi_sec_ctx', 'publisher_filter', r.publisher_filter);
      DBMS_SESSION.SET_CONTEXT('bi_sec_ctx', 'customer_group', r.customer_group);
    END LOOP;
  END set_user;

  -- VPD policy function: returns the predicate appended to queries on the table
  FUNCTION publisher_policy(p_schema IN VARCHAR2, p_object IN VARCHAR2) RETURN VARCHAR2 IS
    l_filter VARCHAR2(1000) := SYS_CONTEXT('bi_sec_ctx', 'publisher_filter');
  BEGIN
    IF SYS_CONTEXT('bi_sec_ctx', 'user_id') IS NULL THEN
      RETURN '1=0';   -- no (enabled) OBIEE user in context: deny
    ELSIF l_filter IS NULL THEN
      RETURN NULL;    -- NULL filter: no restriction
    ELSE
      RETURN 'publisher_id IN (''' || REPLACE(l_filter, ',', ''',''') || ''')';
    END IF;
  END publisher_policy;

END bi_sec_ctx_pkg;
/
```

A `customer_group_policy` function follows the same pattern for the tables filtered by customer group.

### 3. Attach a policy to each filtered table

```sql
BEGIN
  DBMS_RLS.ADD_POLICY(
    object_schema   => 'BI',
    object_name     => 'SALES_FACT',
    policy_name     => 'SALES_FACT_PUBLISHER',
    function_schema => 'BI',
    policy_function => 'BI_SEC_CTX_PKG.PUBLISHER_POLICY',
    statement_types => 'SELECT',
    policy_type     => DBMS_RLS.CONTEXT_SENSITIVE);
END;
/

-- to remove
BEGIN
  DBMS_RLS.DROP_POLICY(
    object_schema => 'BI',
    object_name   => 'SALES_FACT',
    policy_name   => 'SALES_FACT_PUBLISHER');
END;
/
```

Repeat for every fact table, dimension table and materialized view (aggregates) that carries the filtered column. In a real data mart this list gets long: territory hierarchy, sell-in, sell-through, sell-out, inventory, forecasts, item master, calendar and customer dimensions, plus their aggregate MVs. Missing one table means that subject area is unfiltered, so keep the list in a script and check it with:

```sql
SELECT object_name, policy_name, function, sel, enable
  FROM all_policies
 WHERE object_owner = 'BI'
 ORDER BY object_name;
```

### 4. Pass the OBIEE user to the database

In the RPD (Administration Tool):

1. The existing **authentication initialization block** against `bi_users` sets the `USER`, `DISPLAYNAME` and `GROUP` session variables.
2. On the **connection pool** used by the protected tables, open *Connection Scripts → Execute before query* and add:

   ```sql
   BEGIN bi_sec_ctx_pkg.set_user('VALUEOF(NQ_SESSION.USER)'); END;
   ```

   This runs on the pooled connection before every query, so the context always matches the user who issued it.
3. On the **database object**, tick **Virtual Private Database**, and mark the `USER` session variable as **Security Sensitive**. Otherwise the BI Server's query cache, which does not know about the database-side filters, can serve one user's cached results to another.

### 5. Test

```sql
EXEC bi_sec_ctx_pkg.set_user('test_partner_user');

SELECT SYS_CONTEXT('bi_sec_ctx', 'publisher_filter') FROM dual;
SELECT bi_sec_ctx_pkg.publisher_policy('BI', 'SALES_FACT') FROM dual;
SELECT COUNT(*) FROM bi.sales_fact;   -- only that user's publishers
```

Then log in to OBIEE as users with different filters and compare the physical SQL in the session log (log level 2+) with the row counts.

## Administering Users and Partners

- **New user:** insert a row into `bi_users` (directly, or through a writeback "User Management" dashboard) with the user ID, display name, hashed password, group, `enable_flag = 'Y'`, and the filter values. `NULL` filters grant full access, so set them deliberately.
- **Disable a user:** set `enable_flag = 'N'`. The authentication block rejects the login and `set_user` loads no context, so the policy returns no rows.
- **New partner group (object-level):**
  1. WebLogic Console → Security Realms → myRealm → Users and Groups → Groups → **New**.
  2. Enterprise Manager → coreapplication → Application Roles → **Create**, and assign the new group to the role.
  3. OBIEE Analytics → Administration → Manage Catalog Groups → add the group to the partner catalog group.

  The group name must be **identical** (case and spaces) in WebLogic, Enterprise Manager and the catalog.

## Changes from the 2013 Version (Lessons Learned)

- **Default deny.** The original policy returned `1=1` whenever the context was empty, so any session that skipped `set_user` (or a disabled or unknown user) saw everything. The version above returns `1=0` when no user is set; give ETL and admin accounts `EXEMPT ACCESS POLICY` instead.
- **Clear the context.** Pooled connections are reused across users; clearing the context first means a user with no row never inherits the previous user's filters.
- **`SELECT` only.** The original applied the policy to `SELECT, INSERT, UPDATE, DELETE`, which also filtered the ETL loads. Reporting users only need `SELECT`.
- **No logging with `COMMIT` in the context procedure.** The original inserted an audit row and committed inside `set_user` on every query. Use OBIEE usage tracking for auditing instead.
- **Passwords:** store a salted hash (or use LDAP/SSO), not a reversibly encrypted password.
- **Better still, use a mapping table instead of a comma-separated list.** Building the predicate by string concatenation is fragile and, if users can edit their own filter values, open to SQL injection. A static predicate also lets Oracle share cursors across users:

  ```sql
  CREATE TABLE bi_user_publishers (
    user_id      VARCHAR2(100) REFERENCES bi_users,
    publisher_id VARCHAR2(30),
    PRIMARY KEY (user_id, publisher_id)
  );

  -- policy function body
  RETURN 'publisher_id IN (SELECT publisher_id FROM bi.bi_user_publishers
                            WHERE user_id = SYS_CONTEXT(''bi_sec_ctx'', ''user_id''))';
  ```

  Use `policy_type => DBMS_RLS.SHARED_CONTEXT_SENSITIVE` when one function serves many tables.

## References

- [Oracle Database Security Guide: Using Oracle Virtual Private Database to Control Data Access](https://docs.oracle.com/en/database/oracle/oracle-database/19/dbseg/using-oracle-vpd-to-control-data-access.html)
- [DBMS_RLS package reference](https://docs.oracle.com/en/database/oracle/oracle-database/19/arpls/DBMS_RLS.html)
- Oracle Fusion Middleware Metadata Repository Builder's Guide for OBIEE 11g: *Virtual Private Database* option and security-sensitive session variables
