package com.example.pesatrack

import android.app.Activity
import android.app.AlertDialog
import android.os.Bundle
import android.widget.ArrayAdapter
import android.widget.Spinner
import java.util.Locale

class CategoryActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val party = intent.getStringExtra("party")?.trim().orEmpty()
        if (party.isEmpty()) {
            finish()
            return
        }
        val categories = listOf("Choose a category") + ReceiptStore.expenseCategories(this)
        val spinner = Spinner(this).apply {
            adapter = ArrayAdapter(this@CategoryActivity, android.R.layout.simple_spinner_item, categories).also {
                it.setDropDownViewResource(android.R.layout.simple_spinner_dropdown_item)
            }
        }
        val dialog = AlertDialog.Builder(this)
            .setTitle("Label payment")
            .setMessage("Choose a category for $party. Future payments to this account will use it too.")
            .setView(spinner)
            .setNegativeButton("Cancel", null)
            .setPositiveButton("Save", null)
            .create()
        dialog.setOnDismissListener { finish() }
        dialog.show()
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener {
            val category = spinner.selectedItem as String
            if (spinner.selectedItemPosition > 0 && ReceiptStore.setPartyExpenseCategory(this, party, category)) {
                dialog.dismiss()
            }
        }
    }
}
