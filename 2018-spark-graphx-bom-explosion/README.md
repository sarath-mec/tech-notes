# Explosion of Hierarchical BOM (Bill of Materials) Data using Spark GraphX and Pregel API

*Technical white paper, August 2018*

Files in this folder:

- [`BomPaper.scala`](BomPaper.scala): full Spark/GraphX implementation
- [`Code Explanation.md`](Code%20Explanation.md): detailed line-by-line walkthrough of the code
- `BOM-Sample.tsv` (full) and `BOM-SampleDataSmall.tsv` (small): sample input; `BOM-SampleOutputSmall.tsv`, `BomPaperOut.csv`: output

## Business Problem

![Hierarchy tree](images/hierarchy-tree.gif)

Hierarchical queries are a feature long available in older databases like Oracle, MySQL, IBM Informix, DB2 etc. In standard SQL:1999 hierarchical queries are implemented by way of recursive common table expressions (CTEs). An alternative syntax is the non-standard `CONNECT BY` construct; it was introduced by Oracle in the 1980s. Prior to Oracle 10g, the construct was only useful for traversing acyclic graphs because it returned an error on detecting any cycles; in version 10g Oracle introduced the `NOCYCLE` feature (and keyword), making the traversal work in the presence of cycles as well. Without common table expressions or a `CONNECT BY` clause it is possible to achieve hierarchical queries with user-defined recursive functions.

Hierarchical queries are not supported in Hive or the Hadoop environment. This is because hierarchical queries need to access the base table multiple times as part of the explosion of parent-child data. This is possible in non-Hive databases due to the implementation of fast indexes, wherein the recursive queries can retrieve the data fast. In Hive, it is not possible to get the rows recursively during the explosion phase due to unavailability of fast indexes and recursive queries.

Today, distributed compute engines are the backbone of many analytic, batch, and streaming applications. Spark provides many advanced features (pivot, analytic window functions, etc.) out of the box to transform data. Hierarchical queries in a Hadoop environment are possible only through a network/graph model, where each child is a node connected by edges and we traverse through the path. Such an implementation is possible in Hadoop through Spark GraphX and the Pregel API. This paper discusses the implementation of the above for the BOM explosion use case, and how we determine the `LEVEL`, `PATH` and any hierarchical calculation.

### Use Case: BOM Explosion

Hierarchical queries are used for data which has a parent and child relationship; for example, manager-employee relationship queries. An advanced use case is BOM explosion, the difference being that a component (child) can be part of multiple assemblies (parents), whereas an employee (child) is usually assigned to a single manager (parent).

## Hierarchical Query Examples in Oracle

**CONNECT BY.** The following hierarchical query uses the `CONNECT BY` clause to define the relationship between employees and managers:

```sql
SELECT employee_id, last_name, manager_id
   FROM employees
   CONNECT BY PRIOR employee_id = manager_id;

EMPLOYEE_ID LAST_NAME                 MANAGER_ID
----------- ------------------------- ----------
        101 Kochhar                          100
        108 Greenberg                        101
        109 Faviet                           108
        110 Chen                             108
        111 Sciarra                          108
        112 Urman                            108
        113 Popp                             108
        200 Whalen                           101
...
```

**LEVEL.** Similar to the preceding example, but uses the `LEVEL` pseudocolumn to show parent and child rows:

```sql
SELECT employee_id, last_name, manager_id, LEVEL
   FROM employees
   CONNECT BY PRIOR employee_id = manager_id;

EMPLOYEE_ID LAST_NAME                 MANAGER_ID      LEVEL
----------- ------------------------- ---------- ----------
        101 Kochhar                          100          1
        108 Greenberg                        101          2
        109 Faviet                           108          3
        110 Chen                             108          3
        111 Sciarra                          108          3
        112 Urman                            108          3
        113 Popp                             108          3
...
```

**START WITH.** Adds a `START WITH` clause to specify a root row for the hierarchy and an `ORDER BY` clause using the `SIBLINGS` keyword to preserve ordering within the hierarchy:

```sql
SELECT last_name, employee_id, manager_id, LEVEL
      FROM employees
      START WITH employee_id = 100
      CONNECT BY PRIOR employee_id = manager_id
      ORDER SIBLINGS BY last_name;

LAST_NAME                 EMPLOYEE_ID MANAGER_ID      LEVEL
------------------------- ----------- ---------- ----------
King                              100                     1
Cambrault                         148        100          2
Bates                             172        148          3
Bloom                             169        148          3
Fox                               170        148          3
Kumar                             173        148          3
Ozer                              168        148          3
Smith                             171        148          3
De Haan                           102        100          2
Hunold                            103        102          3
Austin                            105        103          4
Ernst                             104        103          4
Lorentz                           107        103          4
Pataballa                         106        103          4
Errazuriz                         147        100          2
Ande                              166        147          3
Banda                             167        147          3
...
```

**Cycles and NOCYCLE.** In the `hr.employees` table, Steven King is the head of the company and has no manager. Among his employees is John Russell, the manager of department 80. If we update the table to set Russell as King's manager, we create a loop in the data:

```sql
UPDATE employees SET manager_id = 145
   WHERE employee_id = 100;

SELECT last_name "Employee",
   LEVEL, SYS_CONNECT_BY_PATH(last_name, '/') "Path"
   FROM employees
   WHERE level <= 3 AND department_id = 80
   START WITH last_name = 'King'
   CONNECT BY PRIOR employee_id = manager_id AND LEVEL <= 4;

ERROR:
ORA-01436: CONNECT BY loop in user data
```

The `NOCYCLE` parameter causes Oracle to return the rows in spite of the loop. The `CONNECT_BY_ISCYCLE` pseudocolumn shows which rows contain the cycle:

```sql
SELECT last_name "Employee", CONNECT_BY_ISCYCLE "Cycle",
   LEVEL, SYS_CONNECT_BY_PATH(last_name, '/') "Path"
   FROM employees
   WHERE level <= 3 AND department_id = 80
   START WITH last_name = 'King'
   CONNECT BY NOCYCLE PRIOR employee_id = manager_id AND LEVEL <= 4;

Employee                   Cycle  LEVEL Path
------------------------- ------ ------ -------------------------
Russell                        1      2 /King/Russell
Tucker                         0      3 /King/Russell/Tucker
Bernstein                      0      3 /King/Russell/Bernstein
Hall                           0      3 /King/Russell/Hall
Olsen                          0      3 /King/Russell/Olsen
Cambrault                      0      3 /King/Russell/Cambrault
Tuvault                        0      3 /King/Russell/Tuvault
Partners                       0      2 /King/Partners
King                           0      3 /King/Partners/King
Sully                          0      3 /King/Partners/Sully
McEwen                         0      3 /King/Partners/McEwen
...
```

**CONNECT_BY_ROOT.** Returns the last name of each employee in department 110, each manager above that employee, the number of levels between them, and the path between the two:

```sql
SELECT last_name "Employee", CONNECT_BY_ROOT last_name "Manager",
   LEVEL-1 "Pathlen", SYS_CONNECT_BY_PATH(last_name, '/') "Path"
   FROM employees
   WHERE LEVEL > 1 and department_id = 110
   CONNECT BY PRIOR employee_id = manager_id;

Employee        Manager         Pathlen Path
--------------- ------------ ---------- -----------------------------------
Higgins         Kochhar               1 /Kochhar/Higgins
Gietz           Kochhar               2 /Kochhar/Higgins/Gietz
Gietz           Higgins               1 /Higgins/Gietz
Higgins         King                  2 /King/Kochhar/Higgins
Gietz           King                  3 /King/Kochhar/Higgins/Gietz
```

A `GROUP BY` over `CONNECT_BY_ROOT` returns the total salary of each employee in department 110 and all employees below them:

```sql
SELECT name, SUM(salary) "Total_Salary" FROM (
   SELECT CONNECT_BY_ROOT last_name as name, Salary
      FROM employees
      WHERE department_id = 110
      CONNECT BY PRIOR employee_id = manager_id)
      GROUP BY name;

NAME                      Total_Salary
------------------------- ------------
Gietz                             8300
Higgins                          20300
King                             20300
Kochhar                          20300
```

**SYS_CONNECT_BY_PATH.** Returns the path of employee names from Kochhar to all of Kochhar's employees (and their employees):

```sql
SELECT LPAD(' ', 2*level-1)||SYS_CONNECT_BY_PATH(last_name, '/') "Path"
   FROM employees
   START WITH last_name = 'Kochhar'
   CONNECT BY PRIOR employee_id = manager_id;

Path
---------------------------------------------------------------
 /Kochhar
   /Kochhar/Greenberg
     /Kochhar/Greenberg/Faviet
     /Kochhar/Greenberg/Chen
     /Kochhar/Greenberg/Sciarra
     /Kochhar/Greenberg/Urman
     /Kochhar/Greenberg/Popp
   /Kochhar/Whalen
   /Kochhar/Mavris
   /Kochhar/Baer
   /Kochhar/Higgins
     /Kochhar/Higgins/Gietz
```

## Technical Challenges

- Hive is a massively parallel batch processing engine; data is distributed across many nodes, and data shuffling with iteration is difficult.
- Hive does not have fast indexes to retrieve data by row quickly.
- Even though Hive supports CTEs (common table expressions) using the `WITH` clause, it does not support recursion.
- As a simple analogy, an assembly table with 100 components at different levels needs to be accessed at least 100 times. Because Hive executes queries as parallel batch jobs, accessing the same table 100 times is not advisable.
- The depth of a BOM can be dynamic. The solution must handle varying depth recursively.

## Our Solution

### Technology Stack: Spark GraphX and Pregel API

- GraphX is Apache Spark's API for graphs and graph-parallel computation.
- GraphX unifies ETL, exploratory analysis, and iterative graph computation within a single system. You can view the same data as both graphs and collections, transform and join graphs with RDDs efficiently, and write custom iterative graph algorithms using the Pregel API.
- GraphX competes on performance with the fastest graph systems while retaining Spark's flexibility, fault tolerance, and ease of use.
- In addition to a highly flexible API, GraphX comes with a variety of built-in graph algorithms.

### Sample Data and Expected Output

**Sample input data**

| parent_id | child_id | child_attr | child_qty |
|---|---|---|---:|
| -1 | P00001 | Root Finished Good | 1.00 |
| -1 | P00002 | Root Finished Good | 1.00 |
| P00002 | P00003 | Finished Good - Serialized Buy | 1.00 |
| P00004 | P00005 | Finished Good - Serialized Buy | 1.00 |
| P00006 | P00007 | Subassembly | 8.00 |
| P00008 | P00009 | Subassembly | 1.00 |
| P00002 | P00009 | Finished Good - Serialized Buy | 1.00 |
| P00001 | P00004 | Finished Good - Serialized Buy | 1.00 |
| P00003 | P00006 | Finished Good - Serialized Buy | 1.00 |
| P00010 | P00004 | Finished Good - Serialized Buy | 1.00 |
| P00005 | P00007 | Subassembly | 8.00 |
| P00001 | P00008 | Finished Good - Serialized Buy | 1.00 |

**Expected output data**

| child_id | parent_id | child_attr | root_number | product_of_quantity | path |
|---|---|---|---|---:|---|
| P00009 | P00008 | Subassembly | P00001 | 1 | >P00001(1.0)>P00008(1.0)>P00009(1.0) |
| P00001 | -1 | Root Finished Good | P00001 | 1 | >P00001(1.0) |
| P00006 | P00003 | Finished Good - Serialized Buy | P00002 | 1 | >P00002(1.0)>P00003(1.0)>P00006(1.0) |
| P00008 | P00001 | Finished Good - Serialized Buy | P00001 | 1 | >P00001(1.0)>P00008(1.0) |
| P00005 | P00004 | Finished Good - Serialized Buy | P00001 | 1 | >P00001(1.0)>P00004(1.0)>P00005(1.0) |
| P00002 | -1 | Root Finished Good | P00002 | 1 | >P00002(1.0) |
| P00009 | P00002 | Finished Good - Serialized Buy | P00002 | 1 | >P00002(1.0)>P00009(1.0) |
| P00004 | P00010 | Finished Good - Serialized Buy | P00004 | 1 | >P00004(1.0) |
| P00003 | P00002 | Finished Good - Serialized Buy | P00002 | 1 | >P00002(1.0)>P00003(1.0) |
| P00004 | P00001 | Finished Good - Serialized Buy | P00001 | 1 | >P00001(1.0)>P00004(1.0) |
| P00007 | P00006 | Subassembly | P00002 | 8 | >P00002(1.0)>P00003(1.0)>P00006(1.0)>P00007(8.0) |
| P00007 | P00005 | Subassembly | P00001 | 8 | >P00001(1.0)>P00004(1.0)>P00005(1.0)>P00007(8.0) |

### Code and Explanation

Here are the important blocks in the code and their explanations. See [`BomPaper.scala`](BomPaper.scala) for the full source and [`Code Explanation.md`](Code%20Explanation.md) for a deeper walkthrough.

```scala
// Load the tab-separated input: parent_id, child_id, child_attr, child_qty
val bomDF = spark.read.option("header", "true").option("sep", "\t").csv(inputPath).repartition(5)

// vertices: child_id, parent_id, root (starts as itself), qty, path label, unique key (parent + child)
val vertexDF = bomDF.selectExpr(
  "child_id", "parent_id", "child_id",
  "cast(child_qty as double)",
  "concat(child_id, '(', cast(child_qty as double), ')')",
  "case when parent_id is not null then concat(parent_id, child_id) else child_id end")

// edges: parent record -> child record, using the same unique keys
val edgeDF = bomDF.as("x")
  .join(bomDF.as("y"), $"x.parent_id" === $"y.child_id")
  .selectExpr(
    "case when y.parent_id is null then y.child_id else concat(y.parent_id, y.child_id) end",
    "concat(x.parent_id, x.child_id)")
```

The input file is read into a dataframe, and from it the vertex and edge dataframes are generated. The vertex dataframe has a record for every input record, with a combination of parent and child id that uniquely represents it, plus other features of the record such as quantity and parent id. The edge dataframe links each parent record to its child record using the unique ids of the vertices.

```scala
val hierarchyDF = calcTopLevelHierarchy(vertexDF, edgeDF)
  .map { case (pk, (parent, level, root, products, paths)) =>
    (pk.asInstanceOf[String], parent.asInstanceOf[String], level, root.asInstanceOf[String], products, paths)
  }
  .toDF("child_pk", "parent_pk", "level", "root_number", "products", "paths")
  .flatMap(flatten)
  .toDF("child_pk", "parent_pk", "level", "root_number", "product_of_quantity", "path")
```

The vertex and edge dataframes are passed to a function that uses GraphX to return each component's level, root assembly, and the lists of quantity products and paths (one per path from a root). `flatten` turns these lists into one row per path, and the result is joined back to the input to form the final output of the BOM explosion.

The blocks below show the logic inside the graph function, which uses Pregel to traverse every node in the graph.

```scala
val verticesRDD = vertexDF.rdd.map { x =>
  (MurmurHash3.stringHash(x.get(5).toString).toLong,
    (x.get(0), x.get(1), x.get(2), x.getDouble(3), x.getString(4)))
}

val edgesRDD = edgeDF.rdd.map { x =>
  Edge(MurmurHash3.stringHash(x.get(0).toString).toLong, MurmurHash3.stringHash(x.get(1).toString).toLong, "")
}

val graph = Graph(verticesRDD, edgesRDD).cache()
```

A vertex RDD is created, with a hash key derived from the unique id. Similarly, an edge RDD is created. The resulting graph forms the basis for the Pregel API.

```scala
// message: root, products, paths, isLive
val initialMsg: Msg = (0, List(List(0.0)), List(List("Dummy")), 0)

// vertex attributes: id, level, root, products, paths, qty, label, pk (child_id), parent_id, isLive
val initialGraph = graph.mapVertices((id, v) =>
  (id, 0, v._3, List(List(v._4)), List(List(v._5)), v._4, v._5, v._1, v._2, 0): VertexAttr)

val hierarchy = initialGraph.pregel(initialMsg, Int.MaxValue, EdgeDirection.Out)(setMsg, sendMsg, mergeMsg)
```

Every vertex gets extra attributes that are updated as message passing happens. Pregel then runs three functions, `setMsg`, `sendMsg` and `mergeMsg`, over multiple iterations until no more messages are sent.

```scala
// update a vertex with an incoming message
def setMsg(vertexId: VertexId, value: VertexAttr, message: Msg): VertexAttr = {
  if (message._4 == 1) {
    // a vertex already holding a live value (reached from another assembly) keeps both paths
    val products = if (value._10 == 1) value._4 ::: message._2 else message._2
    val paths = if (value._10 == 1) value._5 ::: message._3 else message._3
    (value._1, value._2 + 1, message._1, products.map(value._6 :: _), paths.map(value._7 :: _),
      value._6, value._7, value._8, value._9, message._4)
  } else {
    value
  }
}
```

`setMsg()` updates the vertex's attributes based on the message it receives from its parent: it increments the level, takes the root, and prepends its own quantity and label to every incoming path. Messages that aren't live are ignored.

```scala
// send the current root, products and paths down to the child
def sendMsg(triplet: EdgeTriplet[VertexAttr, _]): Iterator[(VertexId, Msg)] = {
  val src = triplet.srcAttr
  val isRoot = src._9 == null || src._9 == RootParent // root assemblies start the propagation
  val isLive = if (isRoot) 1 else src._10
  Iterator((triplet.dstId, (src._3, src._4, src._5, isLive)))
}
```

`sendMsg()` passes each node's root, quantity products and paths down to its children. Root assemblies (`parent_id` of `-1`) start the propagation.

```scala
// combine messages from several parents
def mergeMsg(msg1: Msg, msg2: Msg): Msg = {
  if (msg1 == msg2) msg1
  else if (msg1._4 == 1 && msg2._4 == 1) (msg1._1, msg1._2 ::: msg2._2, msg1._3 ::: msg2._3, msg1._4)
  else if (msg1._4 == 1) msg1
  else if (msg2._4 == 1) msg2
  else (msg1._1, msg1._2 ::: msg2._2, msg1._3 ::: msg2._3, msg1._4)
}
```

`mergeMsg()` combines messages a vertex receives from several parents in the same iteration. Live messages win, and when several are live their paths are concatenated, so a component used in multiple assemblies gets one path per assembly.

### Running It

```
spark-submit --class BomPaper bom-paper.jar BOM-SampleDataSmall.tsv output/small
```

The code targets Spark 2.x/3.x with GraphX; this cleaned-up version has not been re-run since the original 2018 run that produced `BomPaperOut.csv`. Arguments are the input TSV (default `BOM-Sample.tsv`) and the output directory (default `output/BomPaperOut`). Output columns: `child_id`, `parent_id`, `child_attr`, `level`, `root_number`, `product_of_quantity`, `path`.

## References

- [Hierarchical and recursive queries in SQL (Wikipedia)](https://en.wikipedia.org/wiki/Hierarchical_and_recursive_queries_in_SQL)
- [Apache Spark GraphX](https://spark.apache.org/graphx/)
- [Processing hierarchical data using Spark GraphX Pregel API (DZone)](https://dzone.com/articles/processing-hierarchical-data-using-spark-graphx-pr)
- [GraphX Programming Guide: Pregel API](https://spark.apache.org/docs/latest/graphx-programming-guide.html#pregel-api)
