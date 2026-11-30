import org.apache.spark.rdd.RDD
import org.apache.spark.sql.Row
import org.apache.spark.graphx._
import org.apache.spark.sql.{DataFrame, SparkSession}

import scala.util.hashing.MurmurHash3

/**
 * Explodes a hierarchical Bill of Materials (parent_id, child_id, child_attr, child_qty)
 * into one row per (component, root assembly) path, with level, root, product of
 * quantities along the path, and the path itself - like Oracle's CONNECT BY.
 *
 * Usage: BomPaper [input.tsv] [outputDir]
 * Root assemblies have parent_id = -1 (or empty).
 */
object BomPaper {

  val RootParent = "-1"
  val PathSeparator = ">"

  // vertex attributes: id, level, root, products, paths, qty, label, pk (child_id), parent_id, isLive
  type VertexAttr = (Long, Int, Any, List[List[Double]], List[List[String]], Double, String, Any, Any, Int)
  // message: root, products, paths, isLive
  type Msg = (Any, List[List[Double]], List[List[String]], Int)

  def main(args: Array[String]): Unit = {
    val inputPath = if (args.length > 0) args(0) else "BOM-Sample.tsv"
    val outputPath = if (args.length > 1) args(1) else "output/BomPaperOut"

    val spark = SparkSession.builder()
      .master("local[*]")
      .appName("BomExplosion")
      .getOrCreate()
    import spark.implicits._
    spark.sparkContext.setLogLevel("ERROR")

    val bomDF = spark.read
      .option("header", "true")
      .option("sep", "\t")
      .csv(inputPath)
      .repartition(5)

    // vertices: child_id, parent_id, root (starts as itself), qty, path label, unique key (parent + child)
    val vertexDF = bomDF.selectExpr(
      "child_id",
      "parent_id",
      "child_id",
      "cast(child_qty as double)",
      "concat(child_id, '(', cast(child_qty as double), ')')",
      "case when parent_id is not null then concat(parent_id, child_id) else child_id end")

    // edges: parent record -> child record, using the same unique keys
    val edgeDF = bomDF.as("x")
      .join(bomDF.as("y"), $"x.parent_id" === $"y.child_id")
      .selectExpr(
        "case when y.parent_id is null then y.child_id else concat(y.parent_id, y.child_id) end",
        "concat(x.parent_id, x.child_id)")

    val hierarchyDF = calcTopLevelHierarchy(vertexDF, edgeDF)
      .map { case (pk, (parent, level, root, products, paths)) =>
        (pk.asInstanceOf[String], parent.asInstanceOf[String], level, root.asInstanceOf[String], products, paths)
      }
      .toDF("child_pk", "parent_pk", "level", "root_number", "products", "paths")
      .flatMap(flatten)
      .toDF("child_pk", "parent_pk", "level", "root_number", "product_of_quantity", "path")

    // extend the original rows with the hierarchy columns
    val resultDF = hierarchyDF
      .join(bomDF, bomDF("child_id") === hierarchyDF("child_pk") && bomDF("parent_id") === hierarchyDF("parent_pk"))
      .selectExpr("child_id", "parent_id", "child_attr", "level", "root_number", "product_of_quantity", "path")

    resultDF.repartition(1).write.option("header", "true").csv(outputPath)
    resultDF.show(50, truncate = false)
    spark.stop()
  }

  def calcTopLevelHierarchy(vertexDF: DataFrame, edgeDF: DataFrame): RDD[(Any, (Any, Int, Any, List[Double], List[String]))] = {
    val verticesRDD = vertexDF.rdd.map { x =>
      (MurmurHash3.stringHash(x.get(5).toString).toLong,
        (x.get(0), x.get(1), x.get(2), x.getDouble(3), x.getString(4)))
    }

    val edgesRDD = edgeDF.rdd.map { x =>
      Edge(MurmurHash3.stringHash(x.get(0).toString).toLong, MurmurHash3.stringHash(x.get(1).toString).toLong, "")
    }

    val graph = Graph(verticesRDD, edgesRDD).cache()

    val initialMsg: Msg = (0, List(List(0.0)), List(List("Dummy")), 0)
    val initialGraph = graph.mapVertices((id, v) =>
      (id, 0, v._3, List(List(v._4)), List(List(v._5)), v._4, v._5, v._1, v._2, 0): VertexAttr)

    val hierarchy = initialGraph.pregel(initialMsg, Int.MaxValue, EdgeDirection.Out)(setMsg, sendMsg, mergeMsg)

    hierarchy.vertices.map { case (_, v) =>
      (v._8, (v._9, v._2, v._3, v._4.map(_.reduceLeft(_ * _)), v._5.map(PathSeparator + _.reverse.mkString(PathSeparator))))
    }
  }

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

  // send the current root, products and paths down to the child
  def sendMsg(triplet: EdgeTriplet[VertexAttr, _]): Iterator[(VertexId, Msg)] = {
    val src = triplet.srcAttr
    val isRoot = src._9 == null || src._9 == RootParent // root assemblies start the propagation
    val isLive = if (isRoot) 1 else src._10
    Iterator((triplet.dstId, (src._3, src._4, src._5, isLive)))
  }

  // combine messages from several parents
  def mergeMsg(msg1: Msg, msg2: Msg): Msg = {
    if (msg1 == msg2) msg1
    else if (msg1._4 == 1 && msg2._4 == 1) (msg1._1, msg1._2 ::: msg2._2, msg1._3 ::: msg2._3, msg1._4)
    else if (msg1._4 == 1) msg1
    else if (msg2._4 == 1) msg2
    else (msg1._1, msg1._2 ::: msg2._2, msg1._3 ::: msg2._3, msg1._4)
  }

  def flatten(row: Row): Seq[(String, String, Int, String, Double, String)] = {
    val products = row.getSeq[Double](4)
    val paths = row.getSeq[String](5)
    products.indices.map(i => (row.getString(0), row.getString(1), row.getInt(2), row.getString(3), products(i), paths(i)))
  }
}
